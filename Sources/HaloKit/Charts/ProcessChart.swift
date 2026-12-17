import Foundation

extension Charts {
    /// Chart 3. One instance per process. The instance is the node ID.
    /// The reducer writes `facts.ports` before the step, and adds the `owns` edge when the process appears.
    /// A process that died while Halo was off gets `vanished` after the relaunch, and goes.
    /// A process that ends well, or that a signal ended, goes at once. Only a real failure stays, with its badge.
    /// The reducer takes a node out of the World as soon as it is gone (Reducer.swift, Leave).
    public static let process = Chart<Scope, Event>(id: "process", initial: "running", states: [
        "running": Row(on: [
            "measured": [Go(to: "listening", when: Proc.ports { !$0.isEmpty })],
            "exited": Proc.exits,
            "vanished": [Go(to: "gone")],
        ]),
        "listening": Row(on: [
            "measured": [Go(to: "running", when: Proc.ports { $0.isEmpty })],
            "exited": Proc.exits,
            "vanished": [Go(to: "gone")],
        ]),
        "exited.failed": Row(on: [
            "turnStarted": [Go(to: "gone")],
        ], after: [(.seconds(Proc.failureStays), Go(to: "gone"))], entry: [Proc.fail]),
        // No row enters this state now. A store from an earlier build holds nodes in it, with their timer events.
        "exited.ok": Row(after: [(.seconds(10), Go(to: "gone"))]),
        "gone": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 3.
enum Proc {
    /// How long a failed process stays, in seconds.
    static let failureStays: Int64 = 60
    /// The shell reports a process that a signal ended as 128 plus the signal, such as 137 and 143.
    static let signalBase: Int32 = 128

    static let exits = [
        Go(to: "exited.failed", when: { _, event in status(event).map(isFailure) ?? false }),
        Go(to: "gone"),
    ]

    static func status(_ event: Event) -> Int32? {
        if case .exited(let status) = event.kind { status } else { nil }
    }

    /// A real failure is a status the process chose itself: not 0, and not a signal.
    static func isFailure(_ status: Int32) -> Bool {
        status != 0 && status <= signalBase
    }

    static func ports(_ test: @escaping @Sendable ([UInt16]) -> Bool) -> Test {
        { _, event in
            guard case .ports(let ports)? = event.reading else { return false }
            return test(ports)
        }
    }

    /// Set `facts.exit` and the error mark. The notice is off by default.
    static let fail: Act = { scope, event in
        guard let status = status(event) else { return [] }
        scope.world.nodes[scope.id]?.facts.exit = status
        scope.world.nodes[scope.id]?.flags.insert(.error)
        return [scope.notice(.processFailed, "failed", body: "Exited with status \(status)")]
    }

    /// A process node whose chart ended.
    static func hasLeft(_ node: Node) -> Bool {
        node.kind == .process && node.state == "gone"
    }

    /// A process node that a store from an earlier build still holds, and that this chart would not keep:
    /// it waits after a clean exit, a signal ended it, or its failure is older than a failure stays.
    static func isLeftover(_ node: Node, at now: Date) -> Bool {
        guard node.kind == .process else { return false }
        switch node.state {
        case "exited.ok": return true
        case "exited.failed":
            return !isFailure(node.facts.exit ?? 1) || now.timeIntervalSince(node.since) >= TimeInterval(failureStays)
        default: return false
        }
    }
}
