import HaloKit
import XCTest

/// Shared values of the review tests: a live World, and a run of events through `reduce`.
enum ReviewKit {
    static let core = NodeID("halo/core")
    static let pid = PermissionID("claude-code/permission/p1")
    static let linear = NodeID("claude-code/connection/linear@/Users/dev/code/lantern")

    static func live(_ nodes: Node...) -> World {
        var world = World(at: Kit.t0)
        for node in nodes { world.nodes[node.id] = node }
        world.core = "live"
        return world
    }

    /// The events, one second apart, about `subject`, with every effect they made.
    static func run(_ world: World, _ kinds: [EventKind], subject: NodeID = Kit.s1, provider: ProviderID = Kit.claude) -> (World, [Effect]) {
        kinds.enumerated().reduce((world, [Effect]())) { result, step in
            let event = Kit.event(step.element, subject, at: Double(step.offset), provider: provider, id: "r\(step.offset)")
            let (next, effects) = reduce(result.0, event)
            return (next, result.1 + effects)
        }
    }

    static func serverCall(_ id: String = "t1") -> ToolCall {
        Kit.call(id, "mcp__linear__get_issue", .call, "LAN-204", server: "linear")
    }
}
