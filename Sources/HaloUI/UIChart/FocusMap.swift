import Foundation
import HaloKit

/// Where the nodes sit and in which order focus visits them. The window builds it from the World and the layout.
public struct FocusMap: Sendable, Equatable {
    public enum Direction: Sendable { case left, right, up, down }

    public var points: [NodeID: CGPoint]
    public var order: [NodeID]
    public var needsYou: Set<NodeID>

    public init(points: [NodeID: CGPoint] = [:], order: [NodeID] = [], needsYou: Set<NodeID> = []) {
        self.points = points
        self.order = order
        self.needsYou = needsYou
    }

    /// The priority of chart 12: needs you, error, working, sleeping, idle, dormant, then longest in state.
    static let ranks: [NodeLook: Int] = [
        .needsYou: 0, .thinking: 2, .tool: 2, .running: 2, .listening: 2, .calling: 2,
        .sleeping: 3, .idle: 4, .ready: 4, .fresh: 4, .settled: 4, .dormant: 5,
    ]

    public static func make(_ world: World, looks: some LookSource, points: [NodeID: CGPoint]) -> FocusMap {
        let ranked = world.nodes.values.compactMap { node -> (Node, Int)? in
            let look = looks.look(of: node)
            guard look != .gone else { return nil }
            return (node, rank(node, look))
        }
        let sorted = ranked.sorted { first, second in
            if first.1 != second.1 { return first.1 < second.1 }
            if first.0.since != second.0.since { return first.0.since < second.0.since }
            return first.0.id.raw < second.0.id.raw
        }
        let waiting = ranked.filter { $0.1 == 0 }.map(\.0.id)
        return FocusMap(points: points, order: sorted.map(\.0.id), needsYou: Set(waiting))
    }

    static func rank(_ node: Node, _ look: NodeLook) -> Int {
        if look == .needsYou { return 0 }
        if node.flags.contains(.error) { return 1 }
        return ranks[look] ?? 6
    }

    /// The node `offset` places away in priority order, wrapping. Without a focus, the first or the last.
    func step(from node: NodeID?, by offset: Int) -> NodeID? {
        guard !order.isEmpty else { return nil }
        guard let node, let index = order.firstIndex(of: node) else { return offset >= 0 ? order.first : order.last }
        return order[(index + offset % order.count + order.count) % order.count]
    }

    func nextNeedingYou(after node: NodeID?) -> NodeID? {
        let waiting = order.filter(needsYou.contains)
        guard !waiting.isEmpty else { return nil }
        guard let node, let index = waiting.firstIndex(of: node) else { return waiting.first }
        return waiting[(index + 1) % waiting.count]
    }

    /// The closest node whose direction from the focus is within 45° of the arrow. A side step costs twice.
    func nearest(from node: NodeID?, toward direction: Direction) -> NodeID? {
        guard let node, let origin = points[node] else { return order.first }
        let scored = points.compactMap { id, point -> (NodeID, CGFloat)? in
            guard id != node else { return nil }
            let (along, side) = Self.split(CGVector(dx: point.x - origin.x, dy: point.y - origin.y), direction)
            guard along > 0, abs(side) <= along else { return nil }
            return (id, along + 2 * abs(side))
        }
        return scored.min { $0.1 == $1.1 ? $0.0.raw < $1.0.raw : $0.1 < $1.1 }?.0
    }

    /// The offset along the arrow and across it. Scene coordinates grow up and right.
    static func split(_ delta: CGVector, _ direction: Direction) -> (along: CGFloat, side: CGFloat) {
        switch direction {
        case .right: (delta.dx, delta.dy)
        case .left: (-delta.dx, delta.dy)
        case .up: (delta.dy, delta.dx)
        case .down: (-delta.dy, delta.dx)
        }
    }
}
