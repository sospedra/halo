import Foundation

/// The five-color rule. A pure function from the graph to a finish for every session and teammate.
/// Subagents, processes and artifacts draw in the muted pair of their owner. A connection is neutral.
public enum Palette {
    /// 1. A node that had a finish keeps it, unless rule 2 forbids it.
    /// 2. Two sessions joined by a `talks` or `becomes` edge, or that use the same artifact or connection,
    ///    never share a finish.
    /// 3. A new node takes the least-used finish that rule 2 allows. Ties break in table order.
    /// 4. When all five are forbidden, it takes the finish least used among its neighbors.
    public static func assign(_ nodes: [NodeID: Node], _ edges: [EdgeID: Edge], previous: [NodeID: Finish]) -> [NodeID: Finish] {
        let sessions = nodes.values.filter { isSession($0.kind) }.map(\.id).sorted { $0.raw < $1.raw }
        let near = neighbors(nodes, edges)
        var result: [NodeID: Finish] = [:]
        for id in sessions {
            guard let kept = previous[id], !(near[id] ?? []).contains(where: { result[$0] == kept }) else { continue }
            result[id] = kept
        }
        for id in sessions where result[id] == nil {
            result[id] = choose(around: (near[id] ?? []).compactMap { result[$0] }, used: Array(result.values))
        }
        return result
    }

    /// The sessions that rule 2 keeps apart from each session.
    public static func neighbors(_ nodes: [NodeID: Node], _ edges: [EdgeID: Edge]) -> [NodeID: Set<NodeID>] {
        var near: [NodeID: Set<NodeID>] = [:]
        var shared: [NodeID: Set<NodeID>] = [:]
        for edge in edges.values {
            guard let from = session(of: edge.from, in: nodes) else { continue }
            if let to = peer(edge, nodes), to != from {
                join([from, to], &near)
            } else if isShared(edge, nodes) {
                shared[edge.to, default: []].insert(from)
            }
        }
        for group in shared.values { join(group, &near) }
        return near
    }

    /// The other session of a `talks` or `becomes` edge.
    static func peer(_ edge: Edge, _ nodes: [NodeID: Node]) -> NodeID? {
        edge.kind == .talks || edge.kind == .becomes ? session(of: edge.to, in: nodes) : nil
    }

    /// An edge into an artifact or a connection, which every session on it shares.
    static func isShared(_ edge: Edge, _ nodes: [NodeID: Node]) -> Bool {
        guard edge.kind == .owns || edge.kind == .uses, let kind = nodes[edge.to]?.kind else { return false }
        return kind == .artifact || kind == .connection
    }

    static func join(_ group: Set<NodeID>, _ near: inout [NodeID: Set<NodeID>]) {
        for id in group { near[id, default: []].formUnion(group.subtracting([id])) }
    }

    static func isSession(_ kind: NodeKind) -> Bool { kind == .session || kind == .teammate }

    /// The session or teammate at the top of a node's owner chain.
    static func session(of id: NodeID, in nodes: [NodeID: Node]) -> NodeID? {
        var current = id
        var seen: Set<NodeID> = []
        while let node = nodes[current], seen.insert(current).inserted {
            if isSession(node.kind) { return current }
            guard let owner = node.owner else { return nil }
            current = owner
        }
        return nil
    }

    static func choose(around taken: [Finish], used: [Finish]) -> Finish {
        let free = Finish.allCases.filter { !taken.contains($0) }
        return least(free.isEmpty ? Finish.allCases : free, in: free.isEmpty ? taken : used)
    }

    /// The candidate counted least often in `counted`. Ties break in table order.
    static func least(_ candidates: [Finish], in counted: [Finish]) -> Finish {
        candidates.min { first, second in
            let a = counted.filter { $0 == first }.count
            let b = counted.filter { $0 == second }.count
            return a == b ? index(first) < index(second) : a < b
        } ?? .sierra
    }

    static func index(_ finish: Finish) -> Int { Finish.allCases.firstIndex(of: finish) ?? 0 }
}
