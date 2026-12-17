import ForceSimulation
import Foundation
import HaloKit

/// The layout of the graph in one of two motions. Lively: one Grape simulation with Halo's forces, the orbit and
/// the pins. Still: a placer that gives each new node a free place once. It is not thread safe: one owner at a
/// time drives it, the background task or a test.
final class LayoutModel {
    private(set) var ids: [NodeID] = []
    private var index: [NodeID: Int] = [:]
    private var nodes: [NodeID: LayoutNode] = [:]
    private var links: [HaloKit.EdgeID: LayoutLink] = [:]
    private var labels: [ProjectID: CGSize] = [:]
    private var motion = LayoutMotion.lively
    private var still = StillPlacer()
    private var simulation: Simulation2D<HaloForces>?
    private var buffers: KineticBuffers?
    private var resolver: OverlapResolver?
    private var bonds: [OverlapResolver.Bond: Double] = [:]
    private var orbits: [(owned: Int, owner: Int, radius: Double)] = []
    private var lengths: [OverlapResolver.Bond: Double] = [:]
    private var pins: [NodeID: Vector] = [:]
    private var version = 0
    private var dragging = false
    /// Ticks left for footprints to part after a change of text alone. The forces stay at rest meanwhile.
    private var parting = 0

    /// No window shows the graph. The layout keeps what it has and runs no tick until one does.
    private var held = false

    var awake: Bool { motion == .lively && !held && (cooling || !orbits.isEmpty || dragging || parting > 0) }

    func hold(_ next: Bool) {
        held = next
        version += 1
    }

    /// The forces still move things, or footprints still part after a change of text.
    var settling: Bool { cooling || (motion == .lively && parting > 0) }

    /// The forces still move things: alpha is above its minimum.
    var cooling: Bool {
        guard motion == .lively, let simulation else { return false }
        return simulation.kinetics.alpha >= LayoutMetrics.alphaMin
    }

    // MARK: - The graph

    /// Takes a whole graph. Known nodes keep their place.
    func load(_ topology: LayoutTopology) {
        var change = LayoutChange()
        let present = Set(topology.nodes.map(\.id))
        change.nodes = topology.nodes
        change.removed = nodes.keys.filter { !present.contains($0) }
        change.removedLinks = Array(links.keys)
        for link in topology.links { change.links[HaloKit.EdgeID(raw: "\(link.from.raw) \(link.to.raw)")] = link }
        change.labels = topology.labels
        change.motion = topology.motion
        apply(change)
        if !topology.orbits.isEmpty { orbit(topology.orbits) }
    }

    /// Takes what changed. In still motion only new nodes get a place. In lively motion a change of nodes or
    /// links rebuilds the simulation and warms it, and a change of text alone parts the footprints with the forces at rest.
    func apply(_ change: LayoutChange) {
        let turned = change.motion.map { $0 != motion } ?? false
        if turned { keepPlaces() }
        let structural = take(change)
        motion = change.motion ?? motion
        switch motion {
        case .still: place(change, afresh: turned)
        case .lively: structural || turned || simulation == nil ? rebuild() : reshape()
        }
        version += 1
    }

    /// Stores the change. True when the forces must hear of it: nodes or links came, went or changed beyond their text.
    private func take(_ change: LayoutChange) -> Bool {
        var structural = false
        for id in change.removed where nodes.removeValue(forKey: id) != nil {
            pins[id] = nil
            structural = true
        }
        for node in change.nodes {
            structural = structural || !Self.sameForces(nodes[node.id], node)
            nodes[node.id] = node
        }
        for id in change.removedLinks where change.links[id] == nil && links.removeValue(forKey: id) != nil { structural = true }
        for (id, link) in change.links where links[id] != link {
            links[id] = link
            structural = true
        }
        labels = change.labels ?? labels
        return structural
    }

    /// Two nodes the forces cannot tell apart: all but their footprints agree.
    private static func sameForces(_ old: LayoutNode?, _ new: LayoutNode) -> Bool {
        guard var old else { return false }
        old.footprint = new.footprint
        return old == new
    }

    // MARK: - Still

    /// The placer hears the change, then gives a place to what has none. Nothing else moves.
    private func place(_ change: LayoutChange, afresh: Bool) {
        if afresh { startStill() }
        for id in change.removed { still.remove(id) }
        for node in change.nodes { still.put(node) }
        for link in change.links.values where nodes[link.to]?.owner == link.from { still.hold(link.to, at: link.length) }
        if change.labels != nil || afresh { still.label(labels) }
        still.settle()
        if afresh || !change.removed.isEmpty || change.nodes.contains(where: { index[$0.id] == nil }) { order(sorted: false) }
    }

    /// Still motion starts from where the forces left every node.
    private func startStill() {
        let known = positions()
        simulation = nil
        buffers = nil
        resolver = nil
        orbits = []
        parting = 0
        still = StillPlacer()
        for node in nodes.values { still.put(node) }
        for (id, point) in known where nodes[id] != nil { still.set(id, at: pins[id] ?? point) }
        for link in links.values where nodes[link.to]?.owner == link.from { still.hold(link.to, at: link.length) }
    }

    /// Before the motion turns, the places of the motion that ends.
    private func keepPlaces() {
        kept = positions()
    }

    private var kept: [NodeID: Vector] = [:]

    /// The order of the frame. The forces need a stable one: sessions first, then by ID. The placer needs none,
    /// so a still graph keeps its order and adds new nodes at the end.
    private func order(sorted: Bool) {
        if sorted {
            ids = nodes.values.sorted { Self.before($0, $1) }.map(\.id)
        } else {
            ids = ids.filter { nodes[$0] != nil } + nodes.keys.filter { index[$0] == nil }.sorted { $0.raw < $1.raw }
        }
        index = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func before(_ a: LayoutNode, _ b: LayoutNode) -> Bool {
        let ranks = (a.owner == nil ? 0 : 1, b.owner == nil ? 0 : 1)
        return ranks.0 != ranks.1 ? ranks.0 < ranks.1 : a.id.raw < b.id.raw
    }

    // MARK: - Lively

    /// The graph as the forces take it: nodes in their order, links by edge, projects by name.
    private func topology() -> LayoutTopology {
        var topology = LayoutTopology()
        topology.nodes = ids.compactMap { nodes[$0] }
        topology.links = links.sorted { $0.key.raw < $1.key.raw }.map(\.value)
        topology.projects = Array(Set(topology.nodes.compactMap(\.project))).sorted { $0.raw < $1.raw }
        topology.labels = labels.filter { topology.projects.contains($0.key) }
        return topology
    }

    /// Rebuilds the simulation. Known nodes keep their place. New ones start by their owner or project.
    private func rebuild() {
        let previous = simulation == nil ? kept.merging(still.places) { _, new in new } : positions()
        let first = simulation == nil && previous.isEmpty
        let alpha = simulation?.kinetics.alpha ?? LayoutMetrics.reheat
        order(sorted: true)
        let topology = topology()
        let start = Seeds(topology: topology, known: previous).positions()
        build(topology, start: ids.map { start[$0] ?? .zero }, alpha: first ? 1 : max(alpha, LayoutMetrics.reheat))
        still = StillPlacer()
        kept = [:]
        orbit(orbiting)
    }

    /// New footprints and labels for the same nodes and links. The forces stay as they are.
    private func reshape() {
        resolver = Self.resolver(topology(), index: index, bonds: bonds)
        parting = LayoutTuning.partingTicks
    }

    private var orbiting: [NodeID: NodeID] = [:]

    /// Sets which owned things orbit which owner. It needs no rebuild and no reheat. Nothing orbits in still motion.
    func orbit(_ next: [NodeID: NodeID]) {
        orbiting = next
        guard motion == .lively else { return }
        orbits = next.compactMap { owned, owner in
            guard let a = index[owned], let b = index[owner] else { return nil }
            return (a, b, lengths[OverlapResolver.Bond(a, b)] ?? LayoutMetrics.ownedLink)
        }.sorted { $0.owned < $1.owned }
        version += 1
    }

    private func build(_ topology: LayoutTopology, start: [Vector], alpha: Double) {
        let table = LinkTable(topology.links, index: index)
        lengths = Dictionary(table.lengths.map { (OverlapResolver.Bond($0.key.source, $0.key.target), $0.value) }, uniquingKeysWith: { first, _ in first })
        let forces = HaloForces(
            link: Kinetics2D.LinkForce(stiffness: table.stiffness, originalLength: table.length),
            charge: Kinetics2D.ManyBodyForce(strength: LayoutMetrics.ownedCharge),
            collide: Kinetics2D.CollideForce(radius: .varied(Self.table(topology.nodes.map(\.radius)))),
            cluster: ClusterForce(
                members: members(topology), groups: topology.projects.count,
                pull: LayoutMetrics.projectPull, gravity: LayoutMetrics.centerPull
            )
        )
        let fixation = ids.map { pins[$0] }
        let made = Simulation(
            nodeCount: ids.count, links: table.edges, forceField: forces, initialAlpha: alpha,
            alphaMin: LayoutMetrics.alphaMin, alphaDecay: LayoutMetrics.alphaDecay,
            position: start, fixation: fixation
        )
        simulation = made
        buffers = KineticBuffers(made.kinetics)
        bonds = table.bonds
        resolver = Self.resolver(topology, index: index, bonds: bonds)
    }

    private static func table(_ values: [Double]) -> (Int) -> Double {
        { values.indices.contains($0) ? values[$0] : 1 }
    }

    /// The sessions of each project, by node index. Dormant ones feel less of the pull.
    private func members(_ topology: LayoutTopology) -> [ClusterMember] {
        let groups = Dictionary(topology.projects.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return topology.nodes.compactMap { node in
            guard let project = node.project, let group = groups[project], let at = index[node.id] else { return nil }
            return ClusterMember(index: at, group: group, resting: node.resting)
        }
    }

    /// The footprints by node index, and each project's nodes, sessions and label.
    static func resolver(_ topology: LayoutTopology, index: [NodeID: Int], bonds: [OverlapResolver.Bond: Double]) -> OverlapResolver {
        let shapes = topology.nodes.map { node in
            let weight = node.project != nil ? LayoutTuning.sessionWeight : 1
            return OverlapResolver.Shape(parts: node.footprint?.parts ?? [], bounds: node.footprint?.bounds ?? .zero, weight: weight)
        }
        let clusters = topology.projects.map { project in
            let members = topology.nodes.filter { $0.cluster == project }
            return OverlapResolver.Cluster(
                members: members.compactMap { index[$0.id] },
                sessions: members.filter { $0.project != nil }.compactMap { index[$0.id] },
                owned: members.filter { $0.project == nil }.compactMap { index[$0.id] },
                label: topology.labels[project]
            )
        }
        return OverlapResolver(shapes: shapes, clusters: clusters, bonds: bonds)
    }

    /// One tick of lively motion: the forces while alpha is above its minimum, then the orbit.
    /// Footprints part after every tick, until they are clear or for a few passes, and for many more
    /// when the forces come to rest.
    func step() {
        guard motion == .lively, let simulation, let buffers else { return }
        let wasCooling = cooling
        simulation.tick()
        let angle = Motion.orbitSpeed / LayoutMetrics.ticksPerSecond
        for orbit in orbits where buffers.fixation[orbit.owned] == nil {
            buffers.position[orbit.owned] = Self.turn(buffers.position[orbit.owned], around: buffers.position[orbit.owner], by: angle, toward: orbit.radius)
        }
        let clear = resolver?.resolve(buffers, passes: LayoutTuning.passes) ?? true
        if wasCooling, !cooling { resolver?.resolve(buffers, passes: LayoutTuning.finalPasses) }
        parting = clear ? 0 : max(0, parting - 1)
        version += 1
    }

    /// One step of an orbit. The radius eases back to the link length, so a footprint that pushes an orbiting
    /// thing out of its way only bends its path for a moment.
    static func turn(_ point: Vector, around center: Vector, by angle: Double, toward radius: Double) -> Vector {
        let offset = rotate(point - center, by: angle)
        let length = (offset * offset).sum().squareRoot()
        guard length > 0 else { return point }
        let eased = length + (radius - length) * LayoutTuning.orbitReturn
        return center + offset * (eased / length)
    }

    static func rotate(_ vector: Vector, by angle: Double) -> Vector {
        Vector(vector.x * cos(angle) - vector.y * sin(angle), vector.x * sin(angle) + vector.y * cos(angle))
    }

    // MARK: - Pins

    /// Pins a node where it is dropped. In lively motion the graph wakes around it. In still motion nothing else moves.
    func pin(_ id: NodeID, at point: Vector, dragging: Bool) {
        pins[id] = point
        version += 1
        guard motion == .lively else { return still.set(id, at: point) }
        self.dragging = dragging
        guard let at = index[id], let buffers else { return }
        buffers.fixation[at] = point
        buffers.position[at] = point
        reheat()
    }

    func free(_ id: NodeID) {
        pins[id] = nil
        version += 1
        guard motion == .lively, let at = index[id], let buffers else { return }
        buffers.fixation[at] = nil
        reheat()
    }

    func isPinned(_ id: NodeID) -> Bool { pins[id] != nil }

    private func reheat() {
        guard let simulation else { return }
        simulation.kinetics.alpha = max(simulation.kinetics.alpha, LayoutMetrics.reheat)
    }

    func positions() -> [NodeID: Vector] {
        guard let buffers else { return still.places }
        return Dictionary(ids.enumerated().map { ($1, buffers.position[$0]) }, uniquingKeysWith: { first, _ in first })
    }

    func frame() -> LayoutFrame {
        var frame = LayoutFrame()
        frame.version = version
        frame.ids = ids
        frame.asleep = !awake
        frame.cooling = cooling
        if let buffers {
            frame.points = ids.indices.map { SIMD2<Float>(buffers.position[$0]) }
        } else {
            frame.points = ids.map { SIMD2<Float>(still.places[$0] ?? .zero) }
            frame.labels = still.labelOrigins.mapValues { SIMD2<Float>($0) }
        }
        return frame
    }
}

/// A link of Grape, by node index.
typealias SimEdge = ForceSimulation.EdgeID<Int>

/// The links of a simulation, by the index pair Grape keys them on.
struct LinkTable {
    var edges: [SimEdge] = []
    var lengths: [SimEdge: Double] = [:]
    var stiffnesses: [SimEdge: Double] = [:]

    init(_ links: [LayoutLink], index: [NodeID: Int]) {
        for link in links {
            guard let from = index[link.from], let to = index[link.to], from != to else { continue }
            let edge = SimEdge(from, to)
            guard lengths[edge] == nil, lengths[SimEdge(to, from)] == nil else { continue }
            edges.append(edge)
            lengths[edge] = link.length
            stiffnesses[edge] = link.stiffness
        }
    }

    var length: Kinetics2D.LinkLength {
        let lengths = lengths
        return .varied { edge, _ in lengths[edge] ?? LayoutMetrics.ownedLink }
    }

    /// The share of a push each linked pair's higher index takes, as the link force splits its own:
    /// the target moves by the source's degree over the sum of both degrees, as in d3.
    var bonds: [OverlapResolver.Bond: Double] {
        var degree: [Int: Double] = [:]
        for edge in edges {
            degree[edge.source, default: 0] += 1
            degree[edge.target, default: 0] += 1
        }
        var bonds: [OverlapResolver.Bond: Double] = [:]
        for edge in edges {
            let source = degree[edge.source] ?? 1
            let target = source / (source + (degree[edge.target] ?? 1))
            bonds[OverlapResolver.Bond(edge.source, edge.target)] = edge.target > edge.source ? target : 1 - target
        }
        return bonds
    }

    /// As in d3: one over the smaller degree of the two ends, times the link's own stiffness.
    var stiffness: Kinetics2D.LinkStiffness {
        let stiffnesses = stiffnesses
        return .varied { edge, lookup in
            let degree = min(lookup.count[edge.source, default: 1], lookup.count[edge.target, default: 1])
            return (stiffnesses[edge] ?? 1) / Double(max(degree, 1))
        }
    }
}

/// Where new nodes start: beside their owner, at the edge of their project's sessions,
/// or on a sunflower around the project's seat, live sessions first, so dormant ones start outside.
struct Seeds {
    let topology: LayoutTopology
    let known: [NodeID: Vector]

    func positions() -> [NodeID: Vector] {
        let present = Set(topology.nodes.map(\.id))
        var placed = known.filter { present.contains($0.key) }
        for project in topology.projects { seat(project, &placed) }
        for _ in 0..<3 {
            for node in topology.nodes where placed[node.id] == nil {
                guard let owner = node.owner, let center = placed[owner] else { continue }
                placed[node.id] = center + jitter(node.id, LayoutMetrics.subagentLink)
            }
        }
        for node in topology.nodes where placed[node.id] == nil { placed[node.id] = jitter(node.id, LayoutMetrics.seedRadius) }
        return placed
    }

    /// The new sessions of a project: on a sunflower around its seat, or around the sessions it already has.
    private func seat(_ project: ProjectID, _ placed: inout [NodeID: Vector]) {
        let sessions = topology.nodes.filter { $0.project == project }
        let fresh = sessions.filter { placed[$0.id] == nil && !$0.resting } + sessions.filter { placed[$0.id] == nil && $0.resting }
        guard !fresh.isEmpty else { return }
        let peers = sessions.compactMap { placed[$0.id] }
        guard !peers.isEmpty else {
            let center = anchor(project)
            for (rank, node) in fresh.enumerated() { placed[node.id] = center + Self.sunflower(rank, step: LayoutTuning.sessionStep) }
            return
        }
        let centroid = peers.reduce(.zero, +) / Double(peers.count)
        let spread = peers.map { (($0 - centroid) * ($0 - centroid)).sum().squareRoot() }.max() ?? 0
        for node in fresh { placed[node.id] = centroid + jitter(node.id, spread + LayoutTuning.sessionStep) }
    }

    /// Each project takes a seat on a sunflower, in the order of `topology.projects`, wider than tall.
    private func anchor(_ project: ProjectID) -> Vector {
        guard let seat = topology.projects.firstIndex(of: project) else { return .zero }
        let point = Self.sunflower(seat, step: LayoutTuning.projectStep, offset: 0.5)
        return Vector(point.x * LayoutMetrics.aspect, point.y)
    }

    /// The seat of a rank on a sunflower: the radius grows with the square root of the rank, the angle by the golden angle.
    static func sunflower(_ rank: Int, step: Double, offset: Double = 0) -> Vector {
        let radius = step * (Double(rank) + offset).squareRoot()
        let angle = Double(rank) * LayoutTuning.goldenAngle + .pi / 4
        return Vector(cos(angle), sin(angle)) * radius
    }

    /// A fixed offset of a given length, with an angle from the node's ID.
    private func jitter(_ id: NodeID, _ length: Double) -> Vector {
        let angle = Double(StableHash.of(id.raw) % 6_283) / 1_000
        return Vector(cos(angle), sin(angle)) * length
    }
}
