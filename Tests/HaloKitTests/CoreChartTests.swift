import HaloKit
import XCTest

/// Chart 10, row for row.
final class CoreChartTests: XCTestCase {
    let chart = Charts.core

    func run(_ kind: EventKind, from state: StatePath, in world: World = World(at: Kit.t0))
        -> (state: StatePath, effects: [Effect], world: World) {
        Kit.step(chart, "core", from: state, in: world, Kit.event(kind, NodeID("halo/core"), provider: Kit.halo))
    }

    func timer(_ name: String) -> TimerID { TimerID(chart: "core", instance: "core", name: name) }

    // Row 1: (none) | lifecycle(.launched) | booting.loading. From any state: the runtime restored the World first
    func test_R12_launchStartsLoadingFromAnyState() {
        for from in ["", "booting.loading", "booting.catchingUp", "live", "draining", "stopped"] {
            XCTAssertEqual(run(.lifecycle(.launched), from: from).state, "booting.loading", from)
        }
    }

    // Row 2: booting.loading | lifecycle(.loaded) | booting.catchingUp
    func test_R12_loadedSnapshotStartsTheCatchUp() {
        XCTAssertEqual(run(.lifecycle(.loaded), from: "booting.loading").state, "booting.catchingUp")
        XCTAssertEqual(run(.lifecycle(.caughtUp), from: "booting.loading").state, "booting.loading")
    }

    /// Timers do not survive a restart, so the loaded World starts them again with the time left.
    func test_R12_loadedWorldRearmsItsTimers() {
        var world = Kit.world(Kit.node(state: "live.sleeping"))
        world.nodes[Kit.s1]?.facts.wake = Wake(at: Kit.at(300))
        let pid = NodeID("system/process/9")
        world.nodes[pid] = Kit.node(pid, .process, state: "exited.failed", owner: Kit.s1, name: "vitest")
        world.nodes[pid]?.since = Kit.at(80)
        let ask = PermissionID("p1")
        world.permissions[ask] = Permission(id: ask, node: Kit.s1, call: Kit.call("t1"), risk: .low, state: "pending", since: Kit.t0)
        world.usage = [UsageWindow(name: "session", used: 0.5, resetsAt: Kit.at(3600), state: "ok")]
        let loaded = Kit.step(chart, "core", from: "booting.loading", in: world, Kit.event(.lifecycle(.loaded), NodeID("halo/core"), at: 100, provider: Kit.halo))
        XCTAssertEqual(loaded.effects.started, [
            TimerID(chart: "session", instance: Kit.s1.raw, name: "wake"): .seconds(260),
            Kit.afterTimer(Charts.process, pid.raw, "exited.failed"): .seconds(40),
            Kit.afterTimer(Charts.permission, ask.raw, "pending"): .seconds(500),
            TimerID(chart: "usageWindow", instance: "session", name: "reset"): .seconds(3500),
        ])
    }

    // Row 3: booting.catchingUp | lifecycle(.caughtUp) | live. Publish the World
    func test_R12_caughtUpGoesLiveAndPublishesTheWorld() {
        let world = Kit.world(Kit.node(state: "dormant"))
        let result = run(.lifecycle(.caughtUp), from: "booting.catchingUp", in: world)
        XCTAssertEqual(result.state, "live")
        XCTAssertEqual(result.effects.patches.first?.nodes.map(\.id), [Kit.s1])
        XCTAssertEqual(result.effects.started[timer("snapshot")], .seconds(300))
        XCTAssertEqual(result.effects.started[timer("sweep")], .seconds(3600))
    }

    // Row 4: live | timer(snapshot), every 5 min | live
    func test_R12_snapshotTimerRepeatsEveryFiveMinutes() {
        let result = run(.timer(timer("snapshot")), from: "live")
        XCTAssertEqual(result.state, "live")
        XCTAssertEqual(result.effects, [.startTimer(timer("snapshot"), .seconds(300))])
    }

    // Row 5: live | timer(sweep), every hour | live
    func test_R12_sweepTimerRepeatsHourlyAndDropsWhatEnded() {
        var world = Kit.world(Kit.node(state: "live.idle"), Kit.node(Kit.sub, .subagent, state: "ended", owner: Kit.s1))
        world.edges[EdgeID(from: Kit.s1, to: Kit.sub, kind: .owns)] = Edge(from: Kit.s1, to: Kit.sub, kind: .owns, last: Kit.t0)
        let result = run(.timer(timer("sweep")), from: "live", in: world)
        XCTAssertEqual(result.state, "live")
        XCTAssertEqual(result.effects.started[timer("sweep")], .seconds(3600))
        XCTAssertEqual(Array(result.world.nodes.keys), [Kit.s1])
        XCTAssertEqual(result.world.edges, [:])
    }

    // Row 6: live | lifecycle(.quitRequested) | draining
    func test_R12_quitDrains() {
        let result = run(.lifecycle(.quitRequested), from: "live")
        XCTAssertEqual(result.state, "draining")
        XCTAssertEqual(Set(result.effects.cancelled), [timer("snapshot"), timer("sweep")])
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, "core", "draining")], .seconds(2))
    }

    // Row 7: draining | lifecycle(.drained), or after 2 s | stopped
    func test_R12_drainedOrTwoSecondsStops() {
        XCTAssertEqual(run(.lifecycle(.drained), from: "draining").state, "stopped")
        XCTAssertEqual(run(.timer(Kit.afterTimer(chart, "core", "draining")), from: "draining").state, "stopped")
        XCTAssertEqual(run(.lifecycle(.drained), from: "stopped").state, "stopped")
    }
}
