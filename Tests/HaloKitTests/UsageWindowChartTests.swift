import HaloKit
import XCTest

/// Chart 7: the guard table, then the two transition rows.
final class UsageWindowChartTests: XCTestCase {
    let chart = Charts.usageWindow
    let hours5: TimeInterval = 5 * 3600

    /// A session window that started 1 hour ago and resets in 4 hours, at `t0`.
    func reading(_ used: Double, name: String = "session", length: TimeInterval? = 5 * 3600) -> UsageWindow {
        UsageWindow(name: name, used: used, resetsAt: Kit.at(4 * 3600), length: length, readAt: Kit.t0)
    }

    func world(_ state: StatePath, used: Double? = nil, name: String = "session", notified: Set<StatePath> = []) -> World {
        var world = World(at: Kit.t0)
        var window = UsageWindow(name: name, used: used, resetsAt: Kit.at(4 * 3600), length: hours5, state: state)
        window.notified = notified
        world.usage = [window]
        return world
    }

    func run(_ window: UsageWindow, from state: StatePath, in world: World? = nil)
        -> (state: StatePath, effects: [Effect], world: World) {
        let event = Kit.event(.usageWindow(window), NodeID("halo/core"))
        return Kit.step(chart, window.name, from: state, in: world ?? self.world(state, name: window.name), event)
    }

    // Guard 1: used is 1 or more | limited | notify with the reset time
    func test_R10_fullWindowIsLimitedAndNotifiesTheReset() throws {
        let result = run(reading(1.0), from: "warn95")
        XCTAssertEqual(result.state, "limited")
        let notice = try XCTUnwrap(result.effects.notices.first)
        XCTAssertEqual(notice.kind, .usage)
        XCTAssertEqual(notice.body, "The session window is used up. It resets in 4 h 0 min")
    }

    // Guard 2: used is 0.95 or more | warn95 | notify
    func test_R10_ninetyFivePercentWarns() {
        let result = run(reading(0.96), from: "ok")
        XCTAssertEqual(result.state, "warn95")
        XCTAssertEqual(result.effects.notices.map(\.body), ["The session window is at 96%"])
    }

    // Guard 3: used is 0.80 or more | warn80 | notify when the setting is on
    func test_R10_eightyPercentWarnsWhenTheSettingIsOn() {
        XCTAssertEqual(run(reading(0.81), from: "ok").effects.notices.count, 1)
        var off = world("ok")
        off.settings["usage.warn80"] = .bool(false)
        let silent = run(reading(0.81), from: "ok", in: off)
        XCTAssertEqual(silent.state, "warn80")
        XCTAssertEqual(silent.effects.notices, [])
    }

    // Guard 4: used is more than the elapsed share plus 0.10 | ahead | no notice
    func test_R10_fastPaceIsAheadWithNoNotice() {
        let result = run(reading(0.31), from: "ok")
        XCTAssertEqual(result.state, "ahead")
        XCTAssertEqual(result.effects.notices, [])
        XCTAssertEqual(run(reading(0.31, name: "spend", length: nil), from: "ok").state, "ok")
    }

    // Guard 5: otherwise | ok
    func test_R10_evenPaceIsOk() {
        XCTAssertEqual(run(reading(0.29), from: "unknown").state, "ok")
        XCTAssertEqual(run(reading(0.25), from: "warn80").state, "ok")
    }

    // Row: any | usageWindow | from the guard table. Store used, resetsAt, the reading time. Timer for resetsAt
    func test_R10_readingIsStoredAndTimesTheReset() {
        let result = run(reading(0.85), from: "warn80", in: world("warn80", notified: ["warn80"]))
        XCTAssertEqual(result.state, "warn80")
        XCTAssertEqual(result.effects.notices, [], "one notice per level and period")
        let window = result.world.usage[0]
        XCTAssertEqual(window.used, 0.85)
        XCTAssertEqual(window.readAt, Kit.t0)
        let reset = TimerID(chart: "usageWindow", instance: "session", name: "reset")
        XCTAssertEqual(result.effects.started[reset], .seconds(4 * 3600))
    }

    // Row: any | timer at resetsAt | unknown. Clear used
    func test_R10_resetClearsTheWindow() {
        let reset = Kit.event(.timer(TimerID(chart: "usageWindow", instance: "session", name: "reset")), provider: Kit.halo)
        let result = Kit.step(chart, "session", from: "limited", in: world("limited", used: 1, notified: ["limited"]), reset)
        XCTAssertEqual(result.state, "unknown")
        XCTAssertNil(result.world.usage[0].used)
        XCTAssertEqual(result.world.usage[0].notified, [])
    }
}
