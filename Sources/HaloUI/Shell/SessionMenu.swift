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
    public var id: String { title }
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
        return SessionAction(title: "End session…", intent: .end(node.id), confirm: confirm, isEnabled: world.canEnd(node.id))
    }

    /// The app menu's Stop all sessions. It ends every session Halo can end, and parks them.
    public static func stopAll(_ world: World) -> SessionAction {
        let count = world.liveSessions.filter(world.canEnd).count
        let confirm = SessionConfirm(
            title: count == 1 ? "Stop 1 session?" : "Stop \(count) sessions?",
            message: "Halo ends each running session and the processes it started. You can resume them at the next launch.",
            button: "Stop all sessions"
        )
        return SessionAction(title: "Stop all sessions", intent: .park, confirm: confirm, isEnabled: count > 0)
    }
}
