import Foundation
import HaloKit

/// What VoiceOver reads for a node. One function builds it from the `Node`, so the value gains each new reading for free.
/// Label: web-perf, Claude session in lantern. Value: Thinking since 15 Dec 2026 at 14:28:00. Context 62 percent. …
public struct NodeSpeech: Sendable, Equatable {
    public var label: String
    public var value: String
    public var hint: String
    /// The kind, as VoiceOver names the role: session, subagent, process, connection or file.
    public var role: String

    public static let hint = "Return opens the inspector."

    /// The speech of a node in a World. Time on screen is relative. The value holds the exact time.
    public static func make(_ node: Node, in world: World, looks: any LookSource) -> NodeSpeech {
        make(node, in: SpeechContext(world, looks: looks))
    }

    /// The speech of a node, with what every node owns counted once for the whole World.
    static func make(_ node: Node, in context: SpeechContext) -> NodeSpeech {
        let look = context.looks.look(of: node)
        let parts = [state(node, look)] + readings(node.facts) + [owned(context.owned[node.id] ?? OwnedCount())]
        let value = parts.compactMap { $0 }.map { $0 + "." }.joined(separator: " ")
        return NodeSpeech(label: label(node, context.world), value: value, hint: hint, role: role(node.kind))
    }

    /// The plain name, then what the node is and where. Search and VoiceOver always use the plain name.
    static func label(_ node: Node, _ world: World) -> String {
        let owner = node.owner.flatMap { world.nodes[$0]?.name }
        switch node.kind {
        case .session, .teammate: return "\(node.name), \(agent(node.provider)) \(role(node.kind)) in \(project(node.project))"
        case .subagent, .process: return "\(node.name), \(role(node.kind))" + (owner.map { " of " + $0 } ?? "")
        case .connection: return "\(node.name), \(role(node.kind)) in \(project(node.project))"
        case .artifact: return "\(node.name), \(role(node.kind))" + (owner.map { " written by " + $0 } ?? "")
        }
    }

    static func role(_ kind: NodeKind) -> String {
        switch kind {
        case .session: "session"
        case .subagent: "subagent"
        case .teammate: "teammate"
        case .process: "process"
        case .connection: "connection"
        case .artifact: "file"
        }
    }

    /// The agent of a provider, as a person names it.
    static func agent(_ provider: ProviderID) -> String {
        provider.raw == "claude-code" ? "Claude" : provider.raw
    }

    static func project(_ project: ProjectID) -> String {
        URL(filePath: project.raw).lastPathComponent
    }

    /// The state with its exact start, such as "Thinking since 15 Dec 2026 at 14:28:00".
    static func state(_ node: Node, _ look: NodeLook) -> String {
        let since = " since " + SpeechWords.exact(node.since)
        if node.flags.contains(.error) { return "Error" + since }
        if node.flags.contains(.compacting) { return "Compacting" }
        switch look {
        case .sleeping: return "Sleeping" + (node.facts.wake.map { ". Next run at " + SpeechWords.exact($0.at) } ?? "")
        case .tool: return SpeechWords.tool(node.facts.tool) + since
        case .listening: return "Listening on port " + node.facts.ports.map(String.init).joined(separator: ", ") + since
        case .exitedFailed: return "Failed" + (node.facts.exit.map { " with exit \($0)" } ?? "") + since
        case .calling, .ready, .failing: return SpeechWords.look(look) + ". " + SpeechWords.count(node.facts.calls, "call")
        default: return SpeechWords.look(look) + since
        }
    }

    /// Context, tasks, lines and cost. A part with no reading is left out.
    static func readings(_ facts: Facts) -> [String?] {
        [
            facts.context.map { "Context \(Int(($0 * 100).rounded())) percent" },
            facts.tasks.flatMap(SpeechWords.tasks),
            facts.lines.map { "\($0.added) lines added, \($0.removed) removed" },
            facts.cost.map { (facts.costIsEstimate ? "About " : "") + SpeechWords.money($0) },
        ]
    }

    /// The subagents a node owns and its failed processes, such as "2 subagents, 1 failed process".
    static func owned(_ count: OwnedCount) -> String? {
        let parts = [
            count.subagents > 0 ? SpeechWords.count(count.subagents, "subagent") : nil,
            count.failed > 0 ? SpeechWords.count(count.failed, "failed process", plural: "failed processes") : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// What one node owns that VoiceOver reads: its subagents and its failed processes.
struct OwnedCount: Equatable {
    var subagents = 0
    var failed = 0
}

/// A World read once for the speech of all its nodes.
struct SpeechContext {
    let world: World
    let looks: any LookSource
    let owned: [NodeID: OwnedCount]

    init(_ world: World, looks: any LookSource) {
        self.world = world
        self.looks = looks
        var owned: [NodeID: OwnedCount] = [:]
        for node in world.nodes.values {
            guard let owner = node.owner else { continue }
            let look = looks.look(of: node)
            if node.kind == .subagent, look != .gone { owned[owner, default: OwnedCount()].subagents += 1 }
            if look == .exitedFailed { owned[owner, default: OwnedCount()].failed += 1 }
        }
        self.owned = owned
    }
}
