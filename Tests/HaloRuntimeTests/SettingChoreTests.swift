import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// The store work that settings ask for: erase history, keep history for N days, and the daily summary time.
final class SettingChoreTests: RuntimeTestCase {
    let surface = SurfaceID("window")

    func set(_ key: String, _ value: SettingValue, on runtime: Runtime) async {
        _ = await runtime.send(.set(Setting(key: key, value: value)), from: surface)
    }

    func session(_ id: String, at moment: Date) -> Event {
        let seed = NodeSeed(kind: .session, project: ProjectID("/Users/dev/code/lantern"), hints: NameHints(title: id))
        return event("a-\(id)", at: moment, about: "claude-code/session/\(id)", .appeared(seed))
    }

    func test_eraseHistoryEmptiesTheStoreAndKeepsSettings() async throws {
        let store = try SQLiteStore(at: file)
        let runtime = try await started(parts(store, reduce: HaloKit.reduce))
        await runtime.feed(session("s1", at: minutes(1)))
        await set("appearance.glow", .number(0.8), on: runtime)
        await runtime.flush()
        try await store.saveSnapshot(await runtime.world)
        let before = try await stored(store)
        XCTAssertFalse(before.isEmpty)

        scheduler.advance(by: 120)
        await set("privacy.eraseHistory", .number(1), on: runtime)
        await runtime.flush()

        let after = try await stored(store)
        XCTAssertEqual(after, [], "no event is left")
        let past = try await store.seekPoint(before: minutes(1.5))
        XCTAssertNil(past.world, "no snapshot of the past is left")
        XCTAssertEqual(past.events, [])
        let usage = try await store.usage(in: DateInterval(start: day0, end: minutes(10)))
        let settings = try await store.settings()
        XCTAssertEqual(usage, [])
        XCTAssertEqual(settings["appearance.glow"], .number(0.8))
        await runtime.stop()

        let again = try await started(parts(try SQLiteStore(at: file), reduce: HaloKit.reduce))
        let restored = await again.world
        XCTAssertEqual(restored.settings["appearance.glow"], .number(0.8), "a restart keeps the settings")
        XCTAssertNotNil(restored.nodes[NodeID("claude-code/session/s1")], "the graph of now stays")
        await again.stop()
    }

    func test_R9_keepHistoryPrunesToItsDays() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal, reduce: HaloKit.reduce))
        await set("sessions.keepHistory", .number(7), on: runtime)
        await runtime.flush()
        let first = await journal.prunes.last
        XCTAssertEqual(first, day0.addingTimeInterval(-7 * 24 * 3600))
        let sweep = TimerID(chart: "core", instance: "core", name: "sweep")
        XCTAssertNotNil(scheduler.pending[sweep])
        scheduler.advance(by: 3600)
        let deadline = ContinuousClock.now + .seconds(5)
        while await journal.prunes.count < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let prunes = await journal.prunes
        let cutoff = try XCTUnwrap(prunes.last)
        XCTAssertEqual(cutoff, day0.addingTimeInterval(3600 - 7 * 24 * 3600))
        await runtime.stop()
    }

    func test_R10_dailySummaryIsArmedForItsLocalTime() async throws {
        var parts = parts(try SQLiteStore(at: file), reduce: HaloKit.reduce)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        parts.calendar = calendar
        let runtime = try await started(parts)
        XCTAssertEqual(scheduler.pending[DailySummary.timer], minutes(18 * 60), "18:00 by default")
        await set(DailySummary.key, .text("07:30"), on: runtime)
        XCTAssertEqual(scheduler.pending[DailySummary.timer], minutes(7 * 60 + 30))
        await set(DailySummary.key, .text("off"), on: runtime)
        XCTAssertNil(scheduler.pending[DailySummary.timer])
        await runtime.stop()
    }
}
