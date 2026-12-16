// HaloKit/Chart.swift
import Foundation

/// `Input` is the event type. HaloKit fixes it to `Event`. HaloUI fixes it to `UIEvent`.
public struct Chart<Context, Input>: Sendable {
    public let id: String
    public let initial: StatePath
    public let states: [StatePath: StateNode<Context, Input>]

    public init(id: String, initial: StatePath, states: [StatePath: StateNode<Context, Input>]) {
        self.id = id
        self.initial = initial
        self.states = states
    }
}
public struct StateNode<Context, Input>: Sendable {
    public var on: [Trigger: [Transition<Context, Input>]] = [:]   // the first transition whose guard passes wins
    public var after: [(Duration, Transition<Context, Input>)] = []
    public var entry: [Action<Context, Input>] = []
    public var exit: [Action<Context, Input>] = []
    public var isFinal = false
    public var initial: StatePath?                                 // a compound state enters this child

    public init(
        on: [Trigger: [Transition<Context, Input>]] = [:], after: [(Duration, Transition<Context, Input>)] = [],
        entry: [Action<Context, Input>] = [], exit: [Action<Context, Input>] = [],
        isFinal: Bool = false, initial: StatePath? = nil
    ) {
        self.on = on
        self.after = after
        self.entry = entry
        self.exit = exit
        self.isFinal = isFinal
        self.initial = initial
    }
}
public struct Transition<Context, Input>: Sendable {
    public var to: StatePath?                                      // nil: stay, run the actions only
    public var when: (@Sendable (Context, Input) -> Bool)?
    public var run: [Action<Context, Input>] = []

    public init(to: StatePath? = nil, when: (@Sendable (Context, Input) -> Bool)? = nil, run: [Action<Context, Input>] = []) {
        self.to = to
        self.when = when
        self.run = run
    }
}
public typealias Action<Context, Input> = @Sendable (inout Context, Input) -> [Effect]
public typealias Trigger = String                                  // the EventKind case name, such as "toolStarted"

public func step<Context: ChartInstance, Input: ChartEvent>(
    _ chart: Chart<Context, Input>, from state: StatePath,
    _ context: inout Context, _ event: Input
) -> (StatePath, [Effect]) {
    Interpreter(chart: chart).step(from: state, &context, event)
}

/// An event a chart can step on.
public protocol ChartEvent {
    var trigger: Trigger { get }                                   // the key into StateNode.on
    var firedTimer: TimerID? { get }                               // set when the event is a fired timer
}

/// A chart context names its instance, so that the timers of two instances never collide.
public protocol ChartInstance {
    var instance: String { get }
}

extension Event: ChartEvent {
    public var trigger: Trigger { kind.name }
    public var firedTimer: TimerID? {
        guard case .timer(let id) = kind else { return nil }
        return id
    }
}
