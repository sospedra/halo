import Foundation
import HaloKit

/// The still layout. A new node takes the free place nearest its owner, or its project, and keeps it.
/// No node that has a place moves for a new one, and no node moves when another leaves.
/// A place is free when no footprint, no project label and no other project's box lies within the gap of it.
struct StillPlacer {
    private(set) var places: [NodeID: Vector] = [:]
    private var nodes: [NodeID: LayoutNode] = [:]
    private var rings: [NodeID: Double] = [:]
    private var children: [NodeID: Set<NodeID>] = [:]
    private var sessions: [ProjectID: Set<NodeID>] = [:]
    private var labels: [ProjectID: CGSize] = [:]
    /// Where each project's label sits now, over its placed sessions.
    private var labelFrames: [ProjectID: CGRect] = [:]
    /// Where each project started: its sessions take the free seats around it, the nearest first.
    private var anchors: [ProjectID: Vector] = [:]
    private var grid = PlaceGrid()

    // MARK: - What the graph holds

    /// Adds a node, or takes its new footprint. A session that grew sends the things it now covers to a new place.
    mutating func put(_ node: LayoutNode) {
        let old = nodes[node.id]
        forget(old)
        nodes[node.id] = node
        if let owner = node.owner { children[owner, default: []].insert(node.id) }
        if let project = node.project { sessions[project, default: []].insert(node.id) }
        guard let place = places[node.id] else { return }
        grid.set(node.id, Self.bounds(node, at: place))
        guard old?.footprint != node.footprint else { return }
        makeRoom(for: node)
    }

    mutating func remove(_ id: NodeID) {
        let project = nodes[id]?.project
        forget(nodes[id])
        nodes[id] = nil
        places[id] = nil
        rings[id] = nil
        grid.remove(id)
        guard let project, sessions[project]?.isEmpty ?? true else { return }
        anchors[project] = nil
        labelFrames[project] = nil
    }

    private mutating func forget(_ node: LayoutNode?) {
        guard let node else { return }
        if let owner = node.owner { children[owner]?.remove(node.id) }
        if let project = node.project { sessions[project]?.remove(node.id) }
    }

    /// The distance an owned node keeps from its owner.
    mutating func hold(_ id: NodeID, at length: Double?) { rings[id] = length }

    mutating func label(_ sizes: [ProjectID: CGSize]) {
        let changed = Set(sizes.keys).union(labels.keys).filter { sizes[$0] != labels[$0] }
        labels = sizes
        for project in changed { moveLabel(of: project) }
    }

    /// Takes a place as it is, such as one the forces gave or a drop. Nothing else moves for it, not even a label.
    mutating func set(_ id: NodeID, at point: Vector) {
        places[id] = point
        guard let node = nodes[id] else { return }
        grid.set(id, Self.bounds(node, at: point))
        guard let project = node.project, labelFrames[project] == nil else { return }
        labelFrames[project] = labelFrame(of: project)
    }

    /// Where each project's label stands: the middle of its bottom edge.
    var labelOrigins: [ProjectID: Vector] {
        labelFrames.mapValues { Vector(Double($0.midX), Double($0.minY)) }
    }

    // MARK: - Placing

    /// Gives a place to every node that has none: each session with all it owns, then the rest.
    /// A label that moved may send owned things to a new place, so it runs a few rounds.
    mutating func settle() {
        for _ in 0..<LayoutTuning.stillRounds {
            let missing = nodes.keys.filter { places[$0] == nil }
            guard !missing.isEmpty else { break }
            for project in projectsInOrder(missing) { seat(project) }
            for id in missing.sorted(by: { $0.raw < $1.raw }) { placeAfterOwner(id, depth: 0) }
        }
    }

    /// An owned thing takes its place once its owner has one.
    private mutating func placeAfterOwner(_ id: NodeID, depth: Int) {
        guard places[id] == nil, let node = nodes[id] else { return }
        if let owner = node.owner, depth < LayoutTuning.stillDepth { placeAfterOwner(owner, depth: depth + 1) }
        placeOwned(id)
    }

    /// Projects with a session to place: the one with the most sessions first, so it sits in the middle.
    private func projectsInOrder(_ missing: [NodeID]) -> [ProjectID] {
        let projects = Set(missing.compactMap { nodes[$0]?.project })
        return projects.sorted { a, b in
            let counts = (sessions[a]?.count ?? 0, sessions[b]?.count ?? 0)
            return counts.0 != counts.1 ? counts.0 > counts.1 : a.raw < b.raw
        }
    }

    private mutating func seat(_ project: ProjectID) {
        let waiting = (sessions[project] ?? []).filter { places[$0] == nil }.sorted { $0.raw < $1.raw }
        let others = boxes(besides: project)
        for id in waiting {
            guard let node = nodes[id] else { continue }
            let place = sessionPlace(node, others, waiting: waiting.count)
            anchors[project] = anchors[project] ?? place
            take(id, place)
            moveLabel(of: project)
            placeFamily(of: id)
        }
    }

    /// Everything a node owns, each with what it owns in turn.
    private mutating func placeFamily(of id: NodeID) {
        for child in (children[id] ?? []).sorted(by: { $0.raw < $1.raw }) where places[child] == nil {
            placeOwned(child)
            placeFamily(of: child)
        }
    }

    private mutating func placeOwned(_ id: NodeID) {
        guard places[id] == nil, let node = nodes[id] else { return }
        guard let owner = node.owner, let center = places[owner] else {
            return take(id, strayPlace(node))
        }
        let first = rings[id] ?? ((nodes[owner]?.radius ?? 0) + LayoutMetrics.ownedLink)
        take(id, ringPlace(node, around: center, from: first))
    }

    private mutating func take(_ id: NodeID, _ point: Vector) {
        places[id] = point
        if let node = nodes[id] { grid.set(id, Self.bounds(node, at: point)) }
    }

    // MARK: - Candidates

    /// Rings around the owner, the nearest first. On each ring the top comes first, then both sides down to the bottom.
    private func ringPlace(_ node: LayoutNode, around center: Vector, from first: Double) -> Vector {
        var last = center + Vector(0, first)
        for ring in 0..<LayoutTuning.stillRings {
            let radius = first + Double(ring) * LayoutTuning.stillRingStep
            let seats = max(8, Int(2 * Double.pi * radius / LayoutTuning.stillArc))
            for seat in 0..<seats {
                last = center + Self.onRing(radius, seat: seat, of: seats)
                if isFree(node, at: last, clearOf: []) { return last }
            }
        }
        return last
    }

    /// Seat 0 is the top. Odd seats go right, even ones left, each one step further down.
    static func onRing(_ radius: Double, seat: Int, of seats: Int) -> Vector {
        let step = 2 * Double.pi / Double(seats)
        let side = seat.isMultiple(of: 2) ? 1.0 : -1.0
        let angle = Double.pi / 2 + side * Double((seat + 1) / 2) * step
        return Vector(cos(angle), sin(angle)) * radius
    }

    /// A session joins the sessions of its project: the free seat nearest the place where the project started.
    /// The first session of a project takes a seat clear of every other project.
    private func sessionPlace(_ node: LayoutNode, _ others: [CGRect], waiting: Int) -> Vector {
        guard let anchor = node.project.flatMap({ anchors[$0] }) ?? middle(of: node.project) else {
            return projectPlace(node, others, sessions: waiting)
        }
        return spiral(from: anchor, .sessions) { isFree(node, at: $0, clearOf: others) } ?? anchor
    }

    /// The middle of a project's placed sessions, for one that the forces placed before the graph went still.
    private func middle(of project: ProjectID?) -> Vector? {
        let peers = project.flatMap { sessions[$0] }?.compactMap { places[$0] } ?? []
        return peers.isEmpty ? nil : peers.reduce(.zero, +) / Double(peers.count)
    }

    /// A new project claims a box around its first seat, as large as its sessions may need, clear of the others.
    private func projectPlace(_ node: LayoutNode, _ others: [CGRect], sessions count: Int) -> Vector {
        let tall = LayoutTuning.stillProjectReach * Double(max(count, 1)).squareRoot() + LayoutTuning.stillProjectMargin
        let wide = tall * LayoutTuning.stillAspect
        let found = spiral(from: .zero, .projects) { point in
            let claim = CGRect(x: point.x - wide, y: point.y - tall, width: 2 * wide, height: 2 * tall)
            return !others.contains { $0.intersects(claim) } && isFree(node, at: point, clearOf: others)
        }
        return found ?? .zero
    }

    /// A node with no owner on the graph and no project of its own: near its project's sessions, or the middle.
    private func strayPlace(_ node: LayoutNode) -> Vector {
        let peers = node.cluster.flatMap { sessions[$0] }?.compactMap { places[$0] } ?? []
        let middle = peers.isEmpty ? Vector.zero : peers.reduce(.zero, +) / Double(peers.count)
        return spiral(from: middle, .sessions) { isFree(node, at: $0, clearOf: []) } ?? middle
    }

    /// A sunflower of seats: how far apart they sit, and how much wider than tall it is.
    struct Seats {
        let step: Double
        let aspect: Double

        static let sessions = Seats(step: LayoutTuning.stillSessionStep, aspect: LayoutTuning.stillAspect)
        static let projects = Seats(step: LayoutTuning.stillProjectStep, aspect: LayoutMetrics.aspect)
    }

    /// The seats of a sunflower around a point, the nearest first. The first that passes wins.
    private func spiral(from center: Vector, _ seats: Seats, _ passes: (Vector) -> Bool) -> Vector? {
        for rank in 0..<LayoutTuning.stillSeats {
            let seat = Seeds.sunflower(rank, step: seats.step)
            let point = center + Vector(seat.x * seats.aspect, seat.y)
            if passes(point) { return point }
        }
        return nil
    }

    // MARK: - Free places

    /// A place is free when no footprint and no label comes within the gap of the node there, no session stands
    /// too close, and it lies clear of the boxes of the other projects.
    private func isFree(_ node: LayoutNode, at point: Vector, clearOf others: [CGRect]) -> Bool {
        let parts = Self.parts(node, at: point)
        let bounds = Self.union(parts)
        let reach = node.project == nil ? LayoutTuning.gap : node.radius + LayoutTuning.stillReach
        for other in grid.near(bounds.insetBy(dx: -reach, dy: -reach)) where other != node.id {
            guard let neighbour = nodes[other], let place = places[other] else { continue }
            if tooClose(node, at: point, to: other) || Self.meet(parts, Self.parts(neighbour, at: place)) { return false }
        }
        if meetsLabel(parts, of: node) { return false }
        return !others.contains { $0.intersects(bounds) }
    }

    /// Two sessions keep room for one ring of owned things each.
    private func tooClose(_ node: LayoutNode, at point: Vector, to other: NodeID) -> Bool {
        guard node.project != nil, let neighbour = nodes[other], neighbour.project != nil, let place = places[other] else { return false }
        let delta = point - place
        return (delta * delta).sum().squareRoot() < node.radius + neighbour.radius + LayoutTuning.stillPitch
    }

    /// A session moves its own project's label, so only the labels of other projects stop it.
    private func meetsLabel(_ parts: [CGRect], of node: LayoutNode) -> Bool {
        labelFrames.contains { project, frame in
            (node.project == nil || project != node.cluster) && Self.meet(parts, [frame])
        }
    }

    /// The boxes of every other project, with the gap two projects keep.
    private func boxes(besides project: ProjectID) -> [CGRect] {
        let gap = LayoutTuning.clusterGap
        return sessions.keys.filter { $0 != project }.compactMap { box(of: $0)?.insetBy(dx: -gap, dy: -gap) }
    }

    /// The label's frame over everything the project has placed: its sessions and what they own.
    private func labelFrame(of project: ProjectID) -> CGRect? {
        guard let size = labels[project], let family = familyBox(of: project) else { return nil }
        return ClusterLabel.frame(size, over: [family])
    }

    /// The box of a project: its placed sessions, what they own, and its label.
    private func box(of project: ProjectID) -> CGRect? {
        guard let family = familyBox(of: project) else { return nil }
        return labelFrames[project].map { family.union($0) } ?? family
    }

    private func familyBox(of project: ProjectID) -> CGRect? {
        let frames = (sessions[project] ?? []).flatMap { familyBounds(of: $0) }
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    private func familyBounds(of id: NodeID) -> [CGRect] {
        guard let node = nodes[id], let place = places[id] else { return [] }
        return [Self.bounds(node, at: place)] + (children[id] ?? []).flatMap { familyBounds(of: $0) }
    }

    // MARK: - Making room

    /// A session that grew, or a label that moved, sends the owned things it covers to a new place.
    /// An owned thing that grew into a neighbour takes a new place itself.
    private mutating func makeRoom(for node: LayoutNode) {
        guard let place = places[node.id] else { return }
        let parts = Self.parts(node, at: place)
        let covered = grid.near(Self.union(parts)).filter { other in
            guard other != node.id, let neighbour = nodes[other], let at = places[other] else { return false }
            return Self.meet(parts, Self.parts(neighbour, at: at))
        }
        guard !covered.isEmpty else { return }
        guard node.project != nil else { return unplace(node.id) }
        for other in covered where nodes[other]?.project == nil { unplace(other) }
    }

    /// Puts the project's label over everything the project has placed. It runs when a session joins the project
    /// or the label's text changes, never when a node leaves, so a node that leaves moves nothing. The label
    /// lands above its own project. An owned thing of another project under it takes a new place.
    private mutating func moveLabel(of project: ProjectID) {
        let frame = labelFrame(of: project)
        guard frame != labelFrames[project] else { return }
        labelFrames[project] = frame
        guard let frame else { return }
        for other in grid.near(frame) {
            guard let neighbour = nodes[other], neighbour.project == nil, let at = places[other] else { continue }
            if Self.meet([frame], Self.parts(neighbour, at: at)) { unplace(other) }
        }
    }

    private mutating func unplace(_ id: NodeID) {
        places[id] = nil
        grid.remove(id)
    }

    // MARK: - Geometry

    /// A node with no footprint keeps its hit area clear.
    static func parts(_ node: LayoutNode, at point: Vector) -> [CGRect] {
        let half = Metrics.hitArea / 2
        let parts = node.footprint?.parts ?? [CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half)]
        return parts.map { $0.offsetBy(dx: CGFloat(point.x), dy: CGFloat(point.y)) }
    }

    static func bounds(_ node: LayoutNode, at point: Vector) -> CGRect { union(parts(node, at: point)) }

    static func union(_ rects: [CGRect]) -> CGRect {
        rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }

    /// True when a part of one comes within the gap of a part of the other.
    static func meet(_ a: [CGRect], _ b: [CGRect]) -> Bool {
        let gap = CGFloat(LayoutTuning.gap)
        return a.contains { rect in
            let grown = rect.insetBy(dx: -gap, dy: -gap)
            return b.contains { grown.intersects($0) }
        }
    }
}

/// The boxes of the placed nodes in square cells, so a place asks only its neighbours.
struct PlaceGrid {
    private var cells: [Cell: Set<NodeID>] = [:]
    private var boxes: [NodeID: CGRect] = [:]

    struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    mutating func set(_ id: NodeID, _ box: CGRect) {
        remove(id)
        boxes[id] = box
        for cell in Self.cells(of: box) { cells[cell, default: []].insert(id) }
    }

    mutating func remove(_ id: NodeID) {
        guard let box = boxes.removeValue(forKey: id) else { return }
        for cell in Self.cells(of: box) {
            cells[cell]?.remove(id)
            if cells[cell]?.isEmpty == true { cells[cell] = nil }
        }
    }

    /// Every node whose box shares a cell with the rectangle.
    func near(_ rect: CGRect) -> Set<NodeID> {
        var found = Set<NodeID>()
        for cell in Self.cells(of: rect) { found.formUnion(cells[cell] ?? []) }
        return found
    }

    static func cells(of rect: CGRect) -> [Cell] {
        let side = LayoutTuning.stillCell
        let columns = Int((Double(rect.minX) / side).rounded(.down))...Int((Double(rect.maxX) / side).rounded(.down))
        let rows = Int((Double(rect.minY) / side).rounded(.down))...Int((Double(rect.maxY) / side).rounded(.down))
        return columns.flatMap { x in rows.map { Cell(x: x, y: $0) } }
    }
}
