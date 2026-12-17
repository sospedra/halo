import HaloKit

/// The question a menu item asks before it acts.
public struct SessionConfirm: Sendable, Equatable {
    public let title: String
    public let message: String
    public let button: String
}

/// One item of the node menu or the app menu that hides or ends sessions.
public struct SessionAction: Identifiable, Sendable, Equatable {
    public let title: String
    public let intent: Intent
    public var confirm: SessionConfirm?
    public var isEnabled = true
    /// Why the item is off, as the menu shows it under the title.
    public var reason: String?
    public var id: String { title }

    /// The item, off and with its reason when something blocks it.
    func blocked(by reason: String?) -> SessionAction {
        var next = self
        next.isEnabled = reason == nil
        next.reason = reason
        return next
    }
}

/// Hide from Halo, Hide project, End session… and Stop all sessions (round 1, items 1, 4 and 6).
public enum SessionMenu {
    /// The items for the node under the pointer. Only a session hides and ends. Any node with a project hides it.
    public static func actions(for node: Node, in world: World) -> [SessionAction] {
        let isSession = node.kind == .session && node.owner == nil
        let session = isSession ? [hide(.node(node.id), "Hide from Halo", "Unhide", world), end(node, world)] : []
        let project = node.project.raw.isEmpty ? [] : [hide(.project(node.project), "Hide project", "Unhide project", world)]
        return session + project
    }

    static func hide(_ target: MuteTarget, _ title: String, _ undo: String, _ world: World) -> SessionAction {
        let hidden = world.hidden[target] != nil
        return SessionAction(title: hidden ? undo : title, intent: .hide(target, !hidden))
    }

    static func end(_ node: Node, _ world: World) -> SessionAction {
        let confirm = SessionConfirm(
            title: "End \(node.name)?",
            message: "Halo stops this session and the processes it started. The terminal tab stays open.",
            button: "End session"
        )
        return SessionAction(title: "End session…", intent: .end(node.id), confirm: confirm).blocked(by: blocked(node.id, in: world))
    }

    public static let notRunning = "This session is not running"
    public static let noProcess = "Halo does not know the process of this session"
    public static let noSession = "No session is running"
    public static let noKnownProcess = "Halo does not know the process of any running session"

    /// Nil when Halo can end the session. Else the reason End session… shows.
    public static func blocked(_ session: NodeID, in world: World) -> String? {
        if world.canEnd(session) { return nil }
        return world.liveSessions.contains(session) ? noProcess : notRunning
    }

    /// The app menu's Stop all sessions. It ends every session Halo can end, and parks them.
    public static func stopAll(_ world: World) -> SessionAction {
        let count = world.liveSessions.filter(world.canEnd).count
        let confirm = SessionConfirm(
            title: count == 1 ? "Stop 1 session?" : "Stop \(count) sessions?",
            message: "Halo ends each running session and the processes it started. You can resume them at the next launch.",
            button: "Stop all sessions"
        )
        let nothing = world.liveSessions.isEmpty ? noSession : noKnownProcess
        return SessionAction(title: "Stop all sessions", intent: .park, confirm: confirm).blocked(by: count > 0 ? nil : nothing)
    }
}
