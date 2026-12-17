import Foundation

extension Charts {
    /// Chart 4. One instance per tool server and project. The instance is the node ID.
    /// The reducer makes the node from the first call through the server and keeps `Node.inFlight`.
    public static let connection = Chart<Scope, Event>(id: "connection", initial: "calling", states: [
        "ready": Row(on: [
            "toolStarted": [Go(to: "calling")],
            "ended": [Go(to: "gone", when: Conn.callersEnded)],
        ], after: [(.seconds(Conn.idle), Go(to: "gone"))]),
        "calling": Row(on: [
            "toolEnded": [
                Go(to: "ready", when: Conn.ended(ok: true, open: false), run: [Conn.count]),
                Go(when: Conn.ended(ok: true, open: true), run: [Conn.count]),
                Go(to: "failing", when: Conn.ended(ok: false, open: false)),
            ],
            "turnEnded": [Go(to: "ready", when: Conn.noOpenCall)],
            "commandEnded": [Go(to: "ready", when: Conn.noOpenCall)],
        ], entry: [Conn.link]),
        "failing": Row(on: [
            "toolStarted": [Go(to: "calling")],
            "ended": [Go(to: "gone", when: Conn.callersEnded)],
        ], after: [(.seconds(Conn.idle), Go(to: "gone"))], entry: [Conn.mark], exit: [Conn.unmark]),
        "gone": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 4.
enum Conn {
    static let idle: Int64 = 24 * 3600

    /// The agent that makes the call: the subagent named in it, or the subject.
    static func caller(_ scope: Scope, _ event: Event) -> NodeID {
        if case .toolStarted(let call) = event.kind { return call.by ?? event.subject }
        return scope.call?.by ?? event.subject
    }

    static func ended(ok: Bool, open: Bool) -> Test {
        { scope, event in
            guard let outcome = event.toolOutcome else { return false }
            let isOk = if case .ok = outcome { true } else { false }
            let isOpen = !(scope.node?.inFlight.isEmpty ?? true)
            return isOk == ok && isOpen == open
        }
    }

    /// The reducer let go a call that never ends: its turn ended, or the person denied it.
    static let noOpenCall: Test = { scope, _ in scope.node?.inFlight.isEmpty ?? true }

    /// Every agent that called this server has ended.
    static let callersEnded: Test = { scope, _ in
        scope.world.edges(into: scope.id).filter { $0.kind == .uses }.allSatisfy { edge in
            scope.world.nodes[edge.from].map(Agent.isEnded) ?? true
        }
    }

    static let link: Act = { scope, event in
        scope.world.link(Edge(from: caller(scope, event), to: scope.id, kind: .uses, last: event.at))
        return []
    }

    static let count: Act = { scope, event in
        scope.world.nodes[scope.id]?.facts.calls += 1
        scope.world.count(Edge(from: caller(scope, event), to: scope.id, kind: .uses, last: event.at))
        return []
    }

    static let mark: Act = { scope, _ in
        scope.world.nodes[scope.id]?.flags.insert(.error)
        return []
    }

    static let unmark: Act = { scope, _ in
        scope.world.nodes[scope.id]?.flags.remove(.error)
        return []
    }
}

/// Facts about agent nodes that other charts read.
enum Agent {
    static func isEnded(_ node: Node) -> Bool { node.state == "ended" }
}
