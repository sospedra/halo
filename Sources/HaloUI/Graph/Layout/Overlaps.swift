import ForceSimulation
import Foundation

/// Moves nodes apart until no two footprints overlap, keeps each project's label clear of its own things,
/// and keeps the boxes of whole projects apart. It moves positions, not velocities, so it holds at rest
/// whatever the forces did on the tick before.
struct OverlapResolver {
    /// One node: its footprint's parts, their union and its weight. A node with no parts keeps nothing clear.
    struct Shape {
        let parts: [CGRect]
        let bounds: CGRect
        let weight: Double
    }

    /// One project: all its nodes, its sessions, the rest, and the size of its label.
    struct Cluster {
        let members: [Int]
        let sessions: [Int]
        let owned: [Int]
        let label: CGSize?
    }

    /// Two nodes a link holds, by their indices, lower first.
    struct Bond: Hashable {
        let a: Int
        let b: Int

        init(_ a: Int, _ b: Int) {
            self.a = min(a, b)
            self.b = max(a, b)
        }
    }

    let shapes: [Shape]
    let clusters: [Cluster]
    /// The share of a push the higher index of a linked pair takes: the link's own share, so the link and
    /// the push never move the pair as a whole, and an owner never drifts after what it owns.
    let bonds: [Bond: Double]

    /// Runs passes until nothing overlaps, or `passes` times. True when everything is clear.
    @discardableResult
    func resolve(_ buffers: KineticBuffers, passes: Int) -> Bool {
        for _ in 0..<passes {
            var moved = separateClusters(buffers)
            moved = separateNodes(buffers) || moved
            moved = clearLabels(buffers) || moved
            if !moved { return true }
        }
        return false
    }

    // MARK: - Nodes

    /// A sweep along x finds the pairs whose boxes meet. Each pair parts along the axis of least overlap.
    private func separateNodes(_ buffers: KineticBuffers) -> Bool {
        let boxes = shapes.indices.map { Self.moved(shapes[$0].bounds, by: buffers.position[$0]) }
        let order = shapes.indices.filter { !shapes[$0].parts.isEmpty }.sorted { boxes[$0].minX < boxes[$1].minX }
        var moved = false
        for (rank, a) in order.enumerated() {
            for b in order[(rank + 1)...] {
                guard boxes[b].minX < boxes[a].maxX + LayoutTuning.gap else { break }
                guard boxes[b].minY < boxes[a].maxY + LayoutTuning.gap, boxes[a].minY < boxes[b].maxY + LayoutTuning.gap else { continue }
                moved = part(a, b, buffers) || moved
            }
        }
        return moved
    }

    private func part(_ a: Int, _ b: Int, _ buffers: KineticBuffers) -> Bool {
        guard let push = deepest(a, b, buffers) else { return false }
        guard let shareB = share(a, b, buffers) else { return false }
        buffers.position[a] -= push * (1 - shareB)
        buffers.position[b] += push * shareB
        return true
    }

    /// The share of the push b takes: all of it when a is pinned, the link's share when a link holds them,
    /// else in inverse to the weights. Nil when both are pinned.
    private func share(_ a: Int, _ b: Int, _ buffers: KineticBuffers) -> Double? {
        let giveA = give(a, buffers)
        let giveB = give(b, buffers)
        switch (giveA > 0, giveB > 0) {
        case (false, false): return nil
        case (false, true): return 1
        case (true, false): return 0
        case (true, true): break
        }
        guard let bonded = bonds[Bond(a, b)] else { return giveB / (giveA + giveB) }
        return a < b ? bonded : 1 - bonded
    }

    /// The shortest push, along one axis, that parts every part of b from every part of a at once.
    /// Parting the deepest pair alone can push b into another part of a, and the next pass pushes it back.
    private func deepest(_ a: Int, _ b: Int, _ buffers: KineticBuffers) -> Vector? {
        Self.parting(Placed(parts: shapes[a].parts, at: buffers.position[a]), Placed(parts: shapes[b].parts, at: buffers.position[b]))
    }

    /// The parts of one footprint and where its node stands. Its rectangles are worked out as they are read,
    /// so the pass that runs for every pair on every tick makes no array.
    struct Placed {
        let parts: [CGRect]
        let at: Vector

        func part(_ index: Int) -> CGRect { OverlapResolver.moved(parts[index], by: at) }

        var bounds: CGRect {
            var box = part(0)
            for index in parts.indices.dropFirst() { box = box.union(part(index)) }
            return box
        }
    }

    /// The four directions b may move, in order of preference when two pushes are as short.
    static let directions = [Vector(1, 0), Vector(-1, 0), Vector(0, 1), Vector(0, -1)]

    /// The shortest of the four pushes that leave no part of b within the gap of a part of a, or nil when none is.
    static func parting(_ a: [CGRect], _ b: [CGRect]) -> Vector? { parting(Placed(parts: a, at: .zero), Placed(parts: b, at: .zero)) }

    static func parting(_ a: Placed, _ b: Placed) -> Vector? {
        guard !a.parts.isEmpty, !b.parts.isEmpty, meet(a, b) else { return nil }
        let boxes = (a.bounds, b.bounds)
        let center = Vector(Double(boxes.1.midX - boxes.0.midX), Double(boxes.1.midY - boxes.0.midY))
        var best: (push: Vector, length: Double)?
        for direction in directions {
            let push = clearance(a, b, along: direction)
            let length = (push * push).sum()
            if let held = best, !shorter(push, length, than: held, toward: center) { continue }
            best = (push, length)
        }
        return best?.push
    }

    /// A push wins when it is shorter, or as short and more along the line between the two centers.
    private static func shorter(_ push: Vector, _ length: Double, than held: (push: Vector, length: Double), toward center: Vector) -> Bool {
        if abs(length - held.length) > 0.01 { return length < held.length }
        return (push * center).sum() > (held.push * center).sum()
    }

    private static func meet(_ a: Placed, _ b: Placed) -> Bool {
        for indexB in b.parts.indices {
            let partB = b.part(indexB)
            for indexA in a.parts.indices where push(a.part(indexA), partB, gap: LayoutTuning.gap) != nil { return true }
        }
        return false
    }

    /// How far b must move along a direction until no part of it meets a part of a. Each step clears the pairs
    /// that still meet, so b never stops inside another part on its way out.
    static func clearance(_ a: Placed, _ b: Placed, along direction: Vector) -> Vector {
        var shift = 0.0
        for _ in 0...(a.parts.count * b.parts.count) {
            let offset = direction * shift
            var needed: Double?
            for indexA in a.parts.indices {
                let partA = a.part(indexA)
                for indexB in b.parts.indices {
                    let moved = b.part(indexB).offsetBy(dx: CGFloat(offset.x), dy: CGFloat(offset.y))
                    guard let step = distance(partA, moved, along: direction) else { continue }
                    needed = max(needed ?? step, step)
                }
            }
            guard let needed else { break }
            shift += needed
        }
        return direction * shift
    }

    /// How far b must move along a direction to keep the gap from a, or nil when it keeps it already.
    static func distance(_ a: CGRect, _ b: CGRect, along direction: Vector) -> Double? {
        guard push(a, b, gap: LayoutTuning.gap) != nil else { return nil }
        let slack = 0.01
        let gap = LayoutTuning.gap
        if direction.x > 0 { return Double(a.maxX - b.minX) + gap + slack }
        if direction.x < 0 { return Double(b.maxX - a.minX) + gap + slack }
        if direction.y > 0 { return Double(a.maxY - b.minY) + gap + slack }
        return Double(b.maxY - a.minY) + gap + slack
    }

    static func bounds(_ rects: [CGRect]) -> CGRect {
        rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }

    /// A pinned node never moves. Otherwise a node gives way in inverse to its weight.
    private func give(_ index: Int, _ buffers: KineticBuffers) -> Double {
        buffers.fixation[index] == nil ? 1 / shapes[index].weight : 0
    }

    // MARK: - Projects

    private func separateClusters(_ buffers: KineticBuffers) -> Bool {
        let boxes = clusters.map { box(of: $0, buffers)?.insetBy(dx: -LayoutTuning.clusterGap / 2, dy: -LayoutTuning.clusterGap / 2) }
        var moved = false
        for i in clusters.indices {
            for j in clusters.indices where j > i {
                guard let a = boxes[i], let b = boxes[j], let push = Self.push(a, b, gap: 0) else { continue }
                shift(clusters[i], by: push * -0.5, buffers)
                shift(clusters[j], by: push * 0.5, buffers)
                moved = true
            }
        }
        return moved
    }

    private func shift(_ cluster: Cluster, by delta: Vector, _ buffers: KineticBuffers) {
        for index in cluster.members where buffers.fixation[index] == nil {
            buffers.position[index] += delta
        }
    }

    /// The box of a project: every footprint of its nodes, and its label.
    private func box(of cluster: Cluster, _ buffers: KineticBuffers) -> CGRect? {
        var box = CGRect.null
        for index in cluster.members where !shapes[index].parts.isEmpty {
            box = box.union(Self.moved(shapes[index].bounds, by: buffers.position[index]))
        }
        guard !box.isNull else { return nil }
        return label(of: cluster, buffers).map { box.union($0) } ?? box
    }

    /// The label's frame over the project's sessions.
    private func label(of cluster: Cluster, _ buffers: KineticBuffers) -> CGRect? {
        guard let size = cluster.label else { return nil }
        var bodies = CGRect.null
        for index in cluster.sessions {
            guard let body = shapes[index].parts.first else { continue }
            bodies = bodies.union(Self.moved(body, by: buffers.position[index]))
        }
        return bodies.isNull ? nil : ClusterLabel.frame(size, over: [bodies])
    }

    /// Things a session owns keep out of their project's label. The label stays where the sessions put it.
    private func clearLabels(_ buffers: KineticBuffers) -> Bool {
        var moved = false
        for cluster in clusters {
            guard let label = label(of: cluster, buffers) else { continue }
            for index in cluster.owned where buffers.fixation[index] == nil {
                moved = clear(index, of: label, buffers) || moved
            }
        }
        return moved
    }

    private func clear(_ index: Int, of label: CGRect, _ buffers: KineticBuffers) -> Bool {
        let gap = CGFloat(LayoutTuning.gap)
        guard Self.moved(shapes[index].bounds, by: buffers.position[index]).insetBy(dx: -gap, dy: -gap).intersects(label) else { return false }
        let placed = Placed(parts: shapes[index].parts, at: buffers.position[index])
        guard let push = Self.parting(Placed(parts: [label], at: .zero), placed) else { return false }
        buffers.position[index] += push
        return true
    }

    // MARK: - Geometry

    static func moved(_ rect: CGRect, by point: Vector) -> CGRect {
        rect.offsetBy(dx: CGFloat(point.x), dy: CGFloat(point.y))
    }

    /// The smallest push along one axis that leaves b at least `gap` from a, or nil when they are that far apart already.
    static func push(_ a: CGRect, _ b: CGRect, gap: Double) -> Vector? {
        let dx = Double(min(a.maxX, b.maxX) - max(a.minX, b.minX)) + gap
        let dy = Double(min(a.maxY, b.maxY) - max(a.minY, b.minY)) + gap
        guard dx > 0, dy > 0 else { return nil }
        let slack = 0.01
        if dx < dy { return Vector(b.midX >= a.midX ? dx + slack : -dx - slack, 0) }
        return Vector(0, b.midY >= a.midY ? dy + slack : -dy - slack)
    }
}
