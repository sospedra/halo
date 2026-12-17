import Foundation

extension Charts {
    /// Chart 10. One instance for the app. The instance is "core".
    /// The runtime saves a snapshot on `timer(snapshot)` and prunes the store on `timer(sweep)`.
    /// It restores the World from the store before it sends `launched`, so `launched` leaves any state.
    public static let core = Chart<Scope, Event>(id: "core", initial: "booting", states: [
        "booting": Row(initial: "booting.loading"),
        "booting.loading": Row(on: [
            "lifecycle": [Core.launched, Core.quit, Go(to: "booting.catchingUp", when: Core.on(.loaded), run: [Core.rearm])],
        ]),
        "booting.catchingUp": Row(on: [
            "lifecycle": [Core.launched, Core.quit, Go(to: "live", when: Core.on(.caughtUp))],
        ]),
        "live": Row(on: [
            "timer": [
                Go(when: Core.fired("snapshot"), run: [Core.restart("snapshot")]),
                Go(when: Core.fired("sweep"), run: [Core.restart("sweep"), Core.sweep]),
                Go(when: Core.fired(DailySummary.timerName), run: [DailySummary.post]),
            ],
            "lifecycle": [Core.launched, Core.quit],
        ], entry: [Core.publishWorld, Core.restart("snapshot"), Core.restart("sweep")], exit: [Core.stopTimers]),
        "draining": Row(on: [
            "lifecycle": [Core.launched, Go(to: "stopped", when: Core.on(.drained))],
        ], after: [(.seconds(2), Go(to: "stopped"))]),
        "stopped": Row(on: ["lifecycle": [Core.launched]]),
    ])
}

/// The guards and actions of chart 10, and the facts about Core that the reducer reads.
/// The runtime arms the daily summary timer, because the time of the setting is local time.
enum Core {
    static let instance = "core"
    static let spans: [String: TimeInterval] = ["snapshot": 300, "sweep": 3600]

    static func isDraining(_ world: World) -> Bool { world.core == "draining" }

    /// Outside live, the reducer emits no notify effect, so a restart catches up in silence.
    static func isLive(_ world: World) -> Bool { world.core == "live" }

    static func timer(_ name: String) -> TimerID { TimerID(chart: "core", instance: instance, name: name) }

    static func on(_ step: Lifecycle) -> Test { { _, event in event.lifecycle == step } }

    /// From any state, a launch starts loading.
    static let launched = Go(to: "booting.loading", when: on(.launched))

    /// A quit drains from booting as from live, so the requests drop and the notifications go back (charts 2 and 8)
    /// even when the person quits before the first scan ends.
    static let quit = Go(to: "draining", when: on(.quitRequested))

    /// The runtime lost its timers in the restart. Every active state starts its timers again with the time left.
    static let rearm: Act = { scope, event in Timers.rearm(scope.world, at: event.at) }

    static func fired(_ name: String) -> Test { { _, event in event.timerName == name } }

    static func restart(_ name: String) -> Act {
        { _, _ in [.startTimer(timer(name), .span(spans[name] ?? 0))] }
    }

    static let stopTimers: Act = { _, _ in spans.keys.sorted().map { .cancelTimer(timer($0)) } }

    /// Every surface gets the whole World when Core enters live.
    static let publishWorld: Act = { scope, event in
        [.publish(Patch.whole(scope.world, WorldPatch(at: event.at)))]
    }

    /// The hourly sweep keeps the World small. History keeps what it drops in the event log.
    static let sweep: Act = { scope, _ in
        Sweep.prune(&scope.world)
        return []
    }
}

/// What the hourly sweep drops from the World: nodes in a final state with their edges,
/// requests no longer pending, composer messages already delivered, files no live node touched,
/// and the hidden and parked marks of nodes that are gone.
enum Sweep {
    static let finalNodeStates: Set<StatePath> = ["ended", "gone"]

    static func prune(_ world: inout World) {
        let done = Set(world.nodes.values.filter { finalNodeStates.contains($0.state) }.map(\.id))
        world.nodes = world.nodes.filter { !done.contains($0.key) }
        world.edges = world.edges.filter { !done.contains($0.value.from) && !done.contains($0.value.to) }
        world.colors = world.colors.filter { !done.contains($0.key) }
        world.permissions = world.permissions.filter { $0.value.state == "pending" }
        world.sends = world.sends.filter { $0.value.state != "delivered" }
        world.paths = world.paths.filter { $0.value.contains { world.nodes[$0] != nil } }
        world.parked = world.parked.filter { world.nodes[$0.key] != nil }
        world.hidden = world.hidden.filter { target, _ in
            if case .node(let id) = target { world.nodes[id] != nil } else { true }
        }
    }
}
