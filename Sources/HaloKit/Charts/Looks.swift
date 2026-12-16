import Foundation

/// What a node looks like now. The charts publish it, so a surface never reads a StatePath.
public enum NodeLook: Sendable, Hashable, CaseIterable {
    // Sessions, subagents and teammates
    case thinking, tool, needsYou, idle, sleeping, dormant
    // Processes
    case running, listening, exitedOK, exitedFailed
    // Connections
    case ready, calling, failing
    // Artifacts
    case fresh, settled, missing
    /// Ended or gone: the node fades out and leaves the graph.
    case gone
}

/// What a line looks like now. The Message chart publishes it for talks lines. Other lines stay steady.
public enum LineLook: Sendable, Hashable, CaseIterable {
    case steady, travelling, delivered, refused, undelivered
}

/// What a permission request looks like now, one case per state of chart 2.
/// Only a pending request shows a card, a notice and a menu bar row.
public enum PermissionLook: Sendable, Hashable, CaseIterable {
    case pending, answered, passed, answeredElsewhere, expired, dropped
}

/// What a message from the composer looks like now, one case per state of chart 11.
public enum SendLook: Sendable, Hashable, CaseIterable {
    case sending, delivered, held, refused
}

/// The looks the charts publish, one row per chart state.
public struct ChartLooks: Sendable {
    public init() {}

    static let nodes: [StatePath: NodeLook] = [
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
        // Charts 3, 4 and 5
        "gone": .gone,
    ]

    static let lines: [StatePath: LineLook] = [
        // Chart 6. Message
        "travelling": .travelling, "delivered": .delivered, "refused": .refused,
        "undelivered": .undelivered, "steady": .steady,
    ]

    static let permissions: [StatePath: PermissionLook] = [
        // Chart 2. Permission
        "pending": .pending, "answered": .answered, "passed": .passed,
        "answeredElsewhere": .answeredElsewhere, "expired": .expired, "dropped": .dropped,
    ]

    static let sends: [StatePath: SendLook] = [
        // Chart 11. Chat send
        "sending": .sending, "delivered": .delivered, "held": .held, "refused": .refused,
    ]

    /// A request with no state yet is pending: chart 2 starts there.
    public func look(of permission: Permission) -> PermissionLook {
        Self.permissions[permission.state] ?? .pending
    }

    public func look(of send: ChatSend) -> SendLook {
        Self.sends[send.state] ?? .sending
    }

    public func look(of node: Node) -> NodeLook {
        Self.nodes[node.state] ?? .idle
    }

    public func look(of edge: Edge) -> LineLook {
        Self.lines[edge.state] ?? .steady
    }
}
