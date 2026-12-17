import Foundation

extension Charts {
    /// Chart 1. One instance per session, subagent and teammate. The instance is the node ID.
    /// The reducer keeps `Node.inFlight` before each step, so "open calls" is its count.
    public static let session = Chart<Scope, Event>(id: "session", initial: "live", states: [
        "live": Row(on: [
            "blocked": [Go(to: "live.blocked", run: [Session.block])],
            "turnEnded": [
                Go(to: "live.idle", when: Session.turnFailed, run: [Session.fail, Session.closeTurn]),
                Go(to: "live.idle", run: [Session.finish, Session.closeTurn]),
            ],
            "vanished": [Go(to: "dormant", when: Session.canRest), Go(to: "ended")],
            "ended": [Go(to: "ended")],
            "timer": [Session.clearError],
        ], initial: "live.idle"),
        "live.idle": Row(on: [
            "turnStarted": [Go(to: "live.working", run: [Session.startTurn])],
            "slept": [Go(to: "live.sleeping", when: Session.canRest)],
        ]),
        "live.working": Row(initial: "live.working.thinking"),
        "live.working.thinking": Row(on: [
            "toolStarted": [Go(to: "live.working.tool", run: [Session.showTool])],
        ], entry: [Session.hideTool]),
        "live.working.tool": Row(on: [
            "toolStarted": [Go(run: [Session.showTool])],
            "toolEnded": [
                Go(to: "live.working.thinking", when: Session.noOpenCall, run: [Session.toolEnded]),
                Go(run: [Session.toolEnded]),
            ],
        ]),
        "live.blocked": Row(on: [
            "unblocked": [Go(to: "live.working")],
            "toolEnded": [Go(to: "live.working")],
            "turnStarted": [Go(to: "live.working")],
        ], exit: [Session.retract]),
        "live.sleeping": Row(on: [
            "slept": [Go(to: "live.sleeping")],
            "timer": [Go(to: "live.idle", when: Session.isWake, run: [Session.clearWake]), Session.clearError],
            "turnStarted": [Go(to: "live.working", run: [Session.startTurn])],
        ], entry: [Session.sleep], exit: [Session.cancelWake]),
        "dormant": Row(on: [
            "appeared": [Go(to: "live.idle")],
            "turnStarted": [Go(to: "live.working", run: [Session.startTurn])],
            "ended": [Go(to: "ended")],
        ]),
        "ended": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 1.
enum Session {
    static let errorSpan: TimeInterval = 2
    static let longTurn: TimeInterval = 30
    static let wakeGrace: TimeInterval = 60

    static func timer(_ scope: Scope, _ name: String) -> TimerID { timer(scope.instance, name) }

    static func timer(_ instance: String, _ name: String) -> TimerID {
        TimerID(chart: "session", instance: instance, name: name)
    }

    // MARK: Guards

    static let turnFailed: Test = { _, event in
        if case .turnEnded(.failed) = event.kind { true } else { false }
    }

    /// A subagent never enters dormant or sleeping. It ends when the process of its owner goes.
    static let canRest: Test = { scope, _ in scope.node?.kind != .subagent }

    static let noOpenCall: Test = { scope, _ in scope.node?.inFlight.isEmpty ?? true }

    static let isWake: Test = { _, event in event.timerName == "wake" }

    // MARK: Actions

    static let block: Act = { scope, event in
        guard case .blocked(let blocker) = event.kind else { return [] }
        scope.world.nodes[scope.id]?.facts.tool = blocker.call
        guard case .permission = blocker else { return [scope.notice(.needsYou, "needsYou", body: blocker.call.summary)] }
        guard !Ask.answersInHalo(scope) else { return [] }   // chart 2 posts the notice with its actions
        return [scope.notice(.needsYou, "needsYou", body: Ask.text(of: blocker.call, scope))]
    }

    static let retract: Act = { scope, _ in [.retract(NoticeID("\(scope.instance)/needsYou"))] }

    static let startTurn: Act = { scope, event in
        scope.world.nodes[scope.id]?.flags.remove(.error)
        scope.world.nodes[scope.id]?.facts.wake = nil
        scope.world.nodes[scope.id]?.turnStart = event.at
        return []
    }

    static let closeTurn: Act = { scope, _ in
        scope.world.nodes[scope.id]?.inFlight = []
        scope.world.nodes[scope.id]?.facts.tool = nil
        scope.world.nodes[scope.id]?.turnStart = nil
        return []
    }

    static let fail: Act = { scope, event in
        guard case .turnEnded(.failed(let reason)) = event.kind else { return [] }
        scope.world.nodes[scope.id]?.flags.insert(.error)
        return [.cancelTimer(timer(scope, "toolError")), scope.notice(.error, "error", body: reason)]
    }

    /// Notify when the turn ran 30 s or more. A subagent's result goes to its owner, so it posts nothing.
    static let finish: Act = { scope, event in
        guard let node = scope.node, node.kind != .subagent, let start = node.turnStart,
              event.at.timeIntervalSince(start) >= longTurn else { return [] }
        return [scope.notice(.turnFinished, "turn", body: "Turn finished")]
    }

    static let showTool: Act = { scope, event in
        guard case .toolStarted(let call) = event.kind else { return [] }
        scope.world.nodes[scope.id]?.facts.tool = call
        return []
    }

    static let hideTool: Act = { scope, _ in
        scope.world.nodes[scope.id]?.facts.tool = nil
        return []
    }

    /// The newest open call shows. A failure sets the error flag for 2 s.
    static let toolEnded: Act = { scope, event in
        let newest = scope.node?.inFlight.last
        scope.world.nodes[scope.id]?.facts.tool = newest
        guard event.failed else { return [] }
        scope.world.nodes[scope.id]?.flags.insert(.error)
        return [.startTimer(timer(scope, "toolError"), .span(errorSpan))]
    }

    static let clearError = Go(when: { _, event in event.timerName == "toolError" }, run: [{ scope, _ in
        scope.world.nodes[scope.id]?.flags.remove(.error)
        return []
    }])

    static let sleep: Act = { scope, event in
        guard case .slept(let wake) = event.kind else { return [] }
        scope.world.nodes[scope.id]?.facts.wake = wake
        let span = wake.at.timeIntervalSince(event.at) + wakeGrace
        return [.startTimer(timer(scope, "wake"), .span(span))]
    }

    static let cancelWake: Act = { scope, _ in [.cancelTimer(timer(scope, "wake"))] }

    static let clearWake: Act = { scope, _ in
        scope.world.nodes[scope.id]?.facts.wake = nil
        return []
    }
}
