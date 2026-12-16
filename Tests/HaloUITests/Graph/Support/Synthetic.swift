import Foundation
import HaloKit

/// Synthetic worlds for the frame budget: many working sessions, each with what it owns.
enum Synthetic {
    static let at = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func world(sessions: Int, perSession: Int) -> World {
        var world = World(at: at)
        for index in 0..<sessions {
            let session = node("session/\(index)", .session, owner: nil, project: index % 8, state: "live.working.thinking")
            world.nodes[session.id] = session
            world.colors[session.id] = Finish.allCases[index % Finish.allCases.count]
            for part in 0..<perSession { own(part, of: session, in: &world) }
        }
        return world
    }

    private static func own(_ part: Int, of session: Node, in world: inout World) {
        let kinds: [(NodeKind, String)] = [(.subagent, "live.working.thinking"), (.process, "running"), (.process, "listening"), (.connection, "ready"), (.artifact, "settled")]
        let (kind, state) = kinds[part % kinds.count]
        var owned = node("\(session.id.raw)/\(part)", kind, owner: session.id, project: 0, state: state)
        owned.project = session.project
        if state == "listening" { owned.facts.ports = [UInt16(3_000 + part)] }
        world.nodes[owned.id] = owned
        var edge = Edge(from: session.id, to: owned.id, kind: kind == .connection ? .uses : .owns, last: at)
        edge.volume = part
        world.edges[edge.id] = edge
    }

    private static func node(_ id: String, _ kind: NodeKind, owner: NodeID?, project: Int, state: String) -> Node {
        var node = Node(
            id: NodeID(id), kind: kind, provider: ProviderID("fixture"), owner: owner,
            project: ProjectID("/Users/dev/code/project-\(project)"), name: "n\(id.count)-\(id.suffix(3))",
            state: state, since: at.addingTimeInterval(-90)
        )
        node.facts.tokens = TokenCount(input: 400_000, output: 60_000)
        node.facts.context = 0.4
        node.facts.cost = 1.25
        return node
    }
}
