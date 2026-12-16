import Foundation

extension Charts {
    /// Chart 3. One instance per process. The instance is the node ID.
    /// The reducer writes `facts.ports` before the step, and adds the `owns` edge when the process appears.
    /// A process that died while Halo was off gets `vanished` after the relaunch, and goes.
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
        "exited.ok": Row(after: [(.seconds(10), Go(to: "gone"))]),
        "exited.failed": Row(on: [
            "turnStarted": [Go(to: "gone")],
        ], after: [(.seconds(600), Go(to: "gone"))], entry: [Proc.fail]),
        "gone": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 3.
enum Proc {
    static let exits = [
        Go(to: "exited.ok", when: { _, event in status(event) == 0 }),
        Go(to: "exited.failed", when: { _, event in status(event).map { $0 != 0 } ?? false }),
    ]

    static func status(_ event: Event) -> Int32? {
        if case .exited(let status) = event.kind { status } else { nil }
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
}
