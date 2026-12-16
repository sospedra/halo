import Foundation

extension Charts {
    /// Chart 10. One instance for the app. The instance is "core".
    /// The runtime saves a snapshot on `timer(snapshot)` and prunes the store on `timer(sweep)`.
    public static let core = Chart<Scope, Event>(id: "core", initial: "booting", states: [
        "booting": Row(initial: "booting.loading"),
        "booting.loading": Row(on: [
            "lifecycle": [Go(to: "booting.catchingUp", when: Core.on(.loaded))],
        ]),
        "booting.catchingUp": Row(on: [
            "lifecycle": [Go(to: "live", when: Core.on(.caughtUp))],
        ]),
        "live": Row(on: [
            "timer": [
                Go(when: Core.fired("snapshot"), run: [Core.restart("snapshot")]),
                Go(when: Core.fired("sweep"), run: [Core.restart("sweep"), Core.sweep]),
            ],
            "lifecycle": [Go(to: "draining", when: Core.on(.quitRequested))],
        ], entry: [Core.publishWorld, Core.restart("snapshot"), Core.restart("sweep")], exit: [Core.stopTimers]),
        "draining": Row(on: [
            "lifecycle": [Go(to: "stopped", when: Core.on(.drained))],
        ], after: [(.seconds(2), Go(to: "stopped"))]),
        "stopped": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 10, and the facts about Core that the reducer reads.
enum Core {
    static let instance = "core"
    static let spans: [String: TimeInterval] = ["snapshot": 300, "sweep": 3600]

    static func isDraining(_ world: World) -> Bool { world.core == "draining" }

    /// Outside live, the reducer emits no notify effect, so a restart catches up in silence.
    static func isLive(_ world: World) -> Bool { world.core == "live" }

    static func timer(_ name: String) -> TimerID { TimerID(chart: "core", instance: instance, name: name) }

    static func on(_ step: Lifecycle) -> Test { { _, event in event.lifecycle == step } }

    static func fired(_ name: String) -> Test { { _, event in event.timerName == name } }

    static func restart(_ name: String) -> Act {
        { _, _ in [.startTimer(timer(name), .span(spans[name] ?? 0))] }
    }

    static let stopTimers: Act = { _, _ in spans.keys.sorted().map { .cancelTimer(timer($0)) } }

    /// Every surface gets the whole World when Core enters live.
    static let publishWorld: Act = { scope, event in
        let world = scope.world
        var patch = WorldPatch(at: event.at)
        patch.nodes = world.nodes.values.sorted { $0.id.raw < $1.id.raw }
        patch.edges = world.edges.values.sorted { $0.id.raw < $1.id.raw }
        patch.permissions = world.permissions.values.sorted { $0.id.raw < $1.id.raw }
        patch.usage = world.usage
        patch.colors = world.colors
        patch.providers = world.providers
        patch.notices = world.notices
        return [.publish(patch)]
    }

    /// The hourly sweep keeps the World small. History keeps what it drops in the event log.
    static let sweep: Act = { scope, _ in
        Sweep.prune(&scope.world)
        return []
    }
}

/// What the hourly sweep drops from the World: nodes in a final state with their edges,
/// requests no longer pending, and composer messages already delivered.
enum Sweep {
    static let finalNodeStates: Set<StatePath> = ["ended", "gone"]

    static func prune(_ world: inout World) {
        let done = Set(world.nodes.values.filter { finalNodeStates.contains($0.state) }.map(\.id))
        world.nodes = world.nodes.filter { !done.contains($0.key) }
        world.edges = world.edges.filter { !done.contains($0.value.from) && !done.contains($0.value.to) }
        world.colors = world.colors.filter { !done.contains($0.key) }
        world.permissions = world.permissions.filter { $0.value.state == "pending" }
        world.sends = world.sends.filter { $0.value.state != "delivered" }
    }
}
