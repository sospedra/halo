import Foundation

/// Edges and their traffic. `Edge.volume` counts the events on an edge in the last hour, by event time:
/// it is the count of `Edge.beats`, the newest 64 event times within the hour.
extension World {
    static let hour: TimeInterval = 3600
    static let beats = 64

    /// The edge, made when it is missing. `edge.last` is the time of the event.
    @discardableResult
    mutating func link(_ edge: Edge) -> EdgeID {
        if edges[edge.id] == nil { edges[edge.id] = edge }
        return edge.id
    }

    /// One more event on the edge, made when it is missing.
    @discardableResult
    mutating func count(_ edge: Edge) -> EdgeID {
        bump(link(edge), at: edge.last)
        return edge.id
    }

    /// One more event on the edge.
    mutating func bump(_ id: EdgeID, at: Date) {
        guard let edge = edges[id] else { return }
        recount(id, beats: edge.beats + [at], at: at)
        edges[id]?.last = max(edge.last, at)
    }

    /// An event on the edge that does not count, such as a message on its way: older events leave the count.
    mutating func touch(_ id: EdgeID, at: Date) {
        guard let edge = edges[id] else { return }
        recount(id, beats: edge.beats, at: at)
        edges[id]?.last = max(edge.last, at)
    }

    /// The edges that count an event older than an hour.
    func stale(at: Date) -> [EdgeID] {
        var stale: [EdgeID] = []
        for index in edges.indices {
            guard let first = edges.values[index].beats.first, at.timeIntervalSince(first) >= Self.hour else { continue }
            stale.append(edges.keys[index])
        }
        return stale
    }

    /// Every edge drops the events older than an hour.
    mutating func fade(at: Date) {
        for id in stale(at: at) {
            recount(id, beats: edges[id]?.beats ?? [], at: at)
        }
    }

    private mutating func recount(_ id: EdgeID, beats: [Date], at: Date) {
        guard var edge = edges[id] else { return }
        edge.beats = Array(beats.filter { at.timeIntervalSince($0) < Self.hour }.sorted().suffix(Self.beats))
        edge.volume = edge.beats.count
        edges[id] = edge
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
