import HaloKit
import HaloUI

/// The looks the charts publish, as one table per chart. HaloKit does not publish them yet,
/// so the tests carry the table. It is the proposal for `Charts`, row for row.
struct StateTableLooks: LookSource {
    static let nodes: [String: NodeLook] = [
        // Chart 1. Session
        "live.working.thinking": .thinking, "live.working.tool": .tool, "live.working": .thinking,
        "live.blocked": .needsYou, "live.idle": .idle, "live.sleeping": .sleeping,
        "dormant": .dormant, "ended": .gone,
        // Chart 3. Process
        "running": .running, "listening": .listening, "exited.ok": .exitedOK, "exited.failed": .exitedFailed,
        // Chart 4. Connection
        "ready": .ready, "calling": .calling, "failing": .failing,
        // Chart 5. Artifact
        "fresh": .fresh, "settled": .settled, "missing": .missing,
        "gone": .gone,
    ]

    static let lines: [String: LineLook] = [
        // Chart 6. Message
        "travelling": .travelling, "delivered": .delivered, "refused": .refused,
        "undelivered": .undelivered, "steady": .steady,
    ]

    func look(of node: Node) -> NodeLook {
        Self.nodes[node.state] ?? .idle
    }

    func look(of edge: Edge) -> LineLook {
        Self.lines[edge.state] ?? .steady
    }
}
