import Foundation
import HaloKit

/// One pending permission request, as every surface shows it.
public struct AskRow: Identifiable, Sendable, Equatable {
    public let id: PermissionID
    public let node: NodeID
    public let name: String          // the asking agent's name
    public let finish: Finish?       // the finish of its dot
    public let call: ToolCall
    public let folder: String?       // the agent's working folder
    public let rule: String?         // the risk rule that matched, for the Risky tag
    public let since: Date
    public var hint: String?         // a passing hint from chart 2, such as: this command needs a click
    /// Permissions › Offer Always allow. Chart 2 allows once while it is off.
    public var alwaysOffered = true

    public init(
        id: PermissionID, node: NodeID, name: String, finish: Finish?, call: ToolCall, folder: String?,
        rule: String?, since: Date, hint: String? = nil
    ) {
        self.id = id
        self.node = node
        self.name = name
        self.finish = finish
        self.call = call
        self.folder = folder
        self.rule = rule
        self.since = since
        self.hint = hint
    }

    /// A risky request shows the Risky tag, offers no Always allow, and takes no ⌘↩.
    public var isRisky: Bool { rule != nil }

    /// The card shows Always allow: the request is not risky and the setting offers it.
    public var offersAlways: Bool { !isRisky && alwaysOffered }
}

/// A question or a plan approval. The agent asks it in its terminal, so its card has one button: Focus terminal.
public struct WaitRow: Identifiable, Sendable, Equatable {
    public var id: NodeID { node }
    public let node: NodeID
    public let name: String
    public let finish: Finish?
    public let call: ToolCall?
    public let since: Date
    public let hasTerminal: Bool

    public init(node: NodeID, name: String, finish: Finish?, call: ToolCall?, since: Date, hasTerminal: Bool) {
        self.node = node
        self.name = name
        self.finish = finish
        self.call = call
        self.since = since
        self.hasTerminal = hasTerminal
    }
}

/// The rows of the four surfaces, read from a World through the published looks.
public enum Asks {
    /// Every pending request, oldest first.
    public static func pending(_ world: World, _ looks: any AskLookSource, hints: [PermissionID: String] = [:]) -> [AskRow] {
        world.permissions.values.filter { looks.look(of: $0) == .pending }
            .sorted { ($0.since, $0.id.raw) < ($1.since, $1.id.raw) }
            .map { row($0, world, hint: hints[$0.id]) }
    }

    /// The requests the terminal answered within the last few seconds, for the note on their cards.
    public static func answeredElsewhere(_ world: World, _ looks: any AskLookSource, now: Date) -> [AskRow] {
        world.permissions.values
            .filter { looks.look(of: $0) == .answeredElsewhere && now.timeIntervalSince($0.since) < Motion.Card.elsewhereNote }
            .sorted { $0.id.raw < $1.id.raw }
            .map { row($0, world, hint: nil) }
    }

    /// Agents that need a person for something other than a permission: a question or a plan approval.
    /// The agent has no pending request, and the call it waits on has no request in the World.
    /// A hidden agent waits on no surface of Halo (chart 14).
    public static func waits(_ world: World, _ looks: any AskLookSource) -> [WaitRow] {
        let asked = Set(world.permissions.values.map { AskedCall(node: $0.node, call: $0.call.id) })
        let asking = Set(world.permissions.values.filter { looks.look(of: $0) == .pending }.map(\.node))
        return world.nodes.values
            .filter { looks.look(of: $0) == .needsYou && !asking.contains($0.id) && !world.isHidden($0.id) }
            .filter { !asked.contains(AskedCall(node: $0.id, call: $0.facts.tool?.id)) }
            .sorted { ($0.since, $0.id.raw) < ($1.since, $1.id.raw) }
            .map { wait($0, world) }
    }

    static func row(_ permission: Permission, _ world: World, hint: String?) -> AskRow {
        let node = world.nodes[permission.node]
        var row = AskRow(
            id: permission.id, node: permission.node, name: node?.name ?? "", finish: finish(of: node, world),
            call: permission.call, folder: node?.facts.folder ?? node?.project.raw, rule: rule(permission.risk),
            since: permission.since, hint: hint
        )
        row.alwaysOffered = world.settings[offerAlways] != .bool(false)
        return row
    }

    static let offerAlways = "permissions.offerAlways"

    static func wait(_ node: Node, _ world: World) -> WaitRow {
        WaitRow(node: node.id, name: node.name, finish: finish(of: node, world), call: node.facts.tool,
                since: node.since, hasTerminal: node.facts.terminal != nil)
    }

    static func rule(_ risk: Risk) -> String? {
        if case .high(let rule) = risk { rule } else { nil }
    }

    /// A subagent wears the finish of the session that owns it.
    static func finish(of node: Node?, _ world: World) -> Finish? {
        guard let node else { return nil }
        return world.colors[node.id] ?? node.owner.flatMap { world.colors[$0] }
    }

    struct AskedCall: Hashable {
        let node: NodeID
        let call: ToolCallID?
    }
}
