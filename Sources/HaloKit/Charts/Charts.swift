import Foundation

/// The statecharts of the domain. Each one is a data table that `step` runs.
/// The UI chart holds view state only, so it lives in HaloUI.
public enum Charts {}

/// A context with no data, for a chart that needs only its instance name, such as the UI chart's stubs.
public struct EmptyContext: ChartInstance, Sendable, Equatable {
    public var instance: String
    public init(instance: String) { self.instance = instance }
}

/// The context of every domain chart: the World that the reducer builds, and the instance that a step runs on.
/// Actions read and change the World. The reducer writes the new state of the instance after the step.
public struct Scope: ChartInstance, Sendable {
    public var world: World
    public var instance: String
    public var call: ToolCall?          // the call that the event ends. Charts 1, 4 and 5 read it
    var touched: Touched?               // the records the event changes, as they were. The patch reads them (Reducer.swift)

    public init(world: World, instance: String = "", call: ToolCall? = nil) {
        self.world = world
        self.instance = instance
        self.call = call
    }
}

typealias Row = StateNode<Scope, Event>
typealias Go = Transition<Scope, Event>
typealias Act = Action<Scope, Event>
typealias Test = @Sendable (Scope, Event) -> Bool

extension Scope {
    var id: NodeID { NodeID(instance) }
    var node: Node? { world.nodes[id] }

    /// A notice about the node of this instance. The reducer drops it when Halo may not post it.
    func notice(_ kind: NoticeKind, _ key: String, body: String) -> Effect {
        notice(Notice(id: NoticeID("\(instance)/\(key)"), kind: kind, title: "", body: body, node: id))
    }

    /// The notice, titled with the name of the node it is about.
    func notice(_ draft: Notice) -> Effect {
        var notice = draft
        notice.title = draft.node.flatMap { world.nodes[$0]?.name } ?? ""
        return .notify(notice)
    }

    func setting(_ key: String) -> SettingValue? { world.settings[key] }

    func isOn(_ key: String, default value: Bool) -> Bool {
        guard case .bool(let on) = world.settings[key] else { return value }
        return on
    }

    func text(_ key: String) -> String? {
        guard case .text(let text) = world.settings[key] else { return nil }
        return text
    }
}

extension Duration {
    /// No chart waits a year. A longer span comes from a wild input, such as a wake time of 1e19 ms.
    static let longestSpan: TimeInterval = 365 * 24 * 3600

    /// A timer span from seconds. A span in the past, or NaN, is zero. A span past a year is a year.
    static func span(_ seconds: TimeInterval) -> Duration {
        .milliseconds(Int64((min(max(0, seconds), longestSpan) * 1000).rounded()))
    }
}

// MARK: - What an event carries

extension Event {
    var intent: Intent? {
        if case .intent(let intent, _) = kind { intent } else { nil }
    }

    var answer: (Command, CommandResult)? {
        if case .commandEnded(let command, let result) = kind { (command, result) } else { nil }
    }

    var lifecycle: Lifecycle? {
        if case .lifecycle(let step) = kind { step } else { nil }
    }

    var timerName: String? { firedTimer?.name }

    var reading: Reading? {
        if case .measured(let reading) = kind { reading } else { nil }
    }

    var toolOutcome: ToolOutcome? {
        if case .toolEnded(_, let outcome) = kind { outcome } else { nil }
    }

    var failed: Bool {
        if case .failed = toolOutcome { true } else { false }
    }
}

extension Blocker {
    var call: ToolCall {
        switch self {
        case .permission(let request): request.call
        case .question(let call), .plan(let call): call
        }
    }
}

extension ToolOutcome {
    var summary: String {
        switch self {
        case .ok(let text), .failed(let text): text
        }
    }
}
