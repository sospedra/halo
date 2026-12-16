import Foundation

/// Edges and their traffic. `Edge.volume` counts the events on an edge in the last hour, by event time.
///
/// An edge keeps only `volume` and `last`, so the count restarts after a silent hour and reaches 0 then.
/// It is exact for traffic that lasts an hour or less, and it over-counts traffic that runs on for longer.
extension World {
    static let hour: TimeInterval = 3600

    /// The edge between two nodes, made when it is missing.
    @discardableResult
    mutating func link(_ from: NodeID, _ to: NodeID, _ kind: EdgeKind, at: Date) -> EdgeID {
        let id = EdgeID(from: from, to: to, kind: kind)
        if edges[id] == nil { edges[id] = Edge(from: from, to: to, kind: kind, last: at) }
        return id
    }

    /// One more event on the edge.
    mutating func bump(_ id: EdgeID, at: Date) {
        touch(id, at: at)
        edges[id]?.volume += 1
    }

    /// Move the edge to `at`. After a silent hour its count starts again from 0.
    mutating func touch(_ id: EdgeID, at: Date) {
        guard let edge = edges[id] else { return }
        if at.timeIntervalSince(edge.last) >= Self.hour { edges[id]?.volume = 0 }
        edges[id]?.last = max(edge.last, at)
    }

    /// Every edge silent for an hour or more counts 0.
    mutating func fade(at: Date) {
        for (id, edge) in edges where edge.volume > 0 && at.timeIntervalSince(edge.last) >= Self.hour {
            edges[id]?.volume = 0
        }
    }

    /// The edges that point at a node.
    func edges(into node: NodeID) -> [Edge] {
        edges.values.filter { $0.to == node }
    }

    /// The node at the top of the owner chain: the session of a subagent, a process or an artifact.
    func root(of node: NodeID) -> NodeID {
        var current = node
        var seen: Set<NodeID> = [node]
        while let owner = nodes[current]?.owner, seen.insert(owner).inserted { current = owner }
        return current
    }
}
