#if HALO_BENCH
import Foundation
import HaloKit

/// A graph for the frame budgets: working sessions that each own 19 things, so 50 sessions make 1,000 nodes
/// and 250 make 5,000. Each session owns subagents, processes, a listening server, a connection and files.
enum SyntheticGraph {
    static let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let perSession = 19

    static func world(sessions: Int) -> World {
        var world = World(at: at)
        for index in 0..<sessions {
            var session = node("session/\(index)", .session, state: "live.working.thinking")
            session.project = ProjectID("/Users/dev/code/project-\(index % 8)")
            world.nodes[session.id] = session
            world.colors[session.id] = Finish.allCases[index % Finish.allCases.count]
            for part in 0..<perSession { own(part, of: session, in: &world) }
        }
        return world
    }

    private static let parts: [(NodeKind, StatePath)] = [
        (.subagent, "live.working.thinking"), (.process, "running"), (.process, "listening"), (.connection, "ready"), (.artifact, "settled"),
    ]

    private static func own(_ part: Int, of session: Node, in world: inout World) {
        let (kind, state) = parts[part % parts.count]
        var owned = node("\(session.id.raw)/\(part)", kind, state: state)
        owned.owner = session.id
        owned.project = session.project
        if kind == .process, part % parts.count == 2 { owned.facts.ports = [UInt16(3_000 + part)] }
        world.nodes[owned.id] = owned
        var edge = Edge(from: session.id, to: owned.id, kind: kind == .connection ? .uses : .owns, last: at)
        edge.volume = part
        world.edges[edge.id] = edge
    }

    private static func node(_ id: String, _ kind: NodeKind, state: StatePath) -> Node {
        var node = Node(
            id: NodeID(id), kind: kind, provider: ProviderID("fixture"),
            project: ProjectID("/Users/dev/code/project-0"), name: "n\(id.count)-\(id.suffix(3))",
            state: state, since: at.addingTimeInterval(-90)
        )
        node.facts.tokens = TokenCount(input: 400_000, output: 60_000)
        node.facts.context = 0.4
        node.facts.cost = 1.25
        return node
    }
}
#endif
