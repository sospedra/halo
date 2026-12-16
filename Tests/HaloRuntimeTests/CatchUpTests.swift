import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// Chart 10 after a launch: the runtime feeds caughtUp once every provider finished its first scan,
/// and it runs the timers that reduce arms again on loaded.
final class CatchUpTests: RuntimeTestCase {
    private let wake = TimerID(chart: "session", instance: "claude-code/session/a", name: "wake")

    func test_R12_caughtUpComesOnceEveryProviderReportedItsFirstScan() async throws {
        let journal = try journal()
        let one = FakeProvider("one")
        let two = FakeProvider("two")
        var parts = parts(journal)
        parts.providers = ProviderRegistry([one, two])
        let runtime = try await started(parts)
        var patches = runtime.patches().makeAsyncIterator()

        one.outbox.yield(firstScan("one-scan", by: one))
        one.outbox.yield(event("one-1"))
        _ = await patches.applied { $0 == "one-1" }
        let waiting = await runtime.world
        XCTAssertEqual(Tally.ids(of: waiting), ["halo/lifecycle/1", "halo/lifecycle/2", "one-1"])

        two.outbox.yield(firstScan("two-scan", by: two))
        let caughtUp = await patches.applied { $0.hasPrefix("halo/lifecycle/") }
        one.outbox.yield(firstScan("one-rescan", by: one))
        one.outbox.yield(event("one-2"))
        _ = await patches.applied { $0 == "one-2" }
        let world = await runtime.world
        XCTAssertEqual(caughtUp, "halo/lifecycle/3")
        XCTAssertEqual(Tally.ids(of: world), ["halo/lifecycle/1", "halo/lifecycle/2", "one-1", "halo/lifecycle/3", "one-2"])

        await runtime.flush()
        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.id.raw), ["halo/lifecycle/1", "halo/lifecycle/2", "one-scan", "one-1", "two-scan", "halo/lifecycle/3", "one-rescan", "one-2"])
        let fed = events.first { $0.id.raw == "halo/lifecycle/3" }
        XCTAssertEqual(fed?.kind, .lifecycle(.caughtUp))
        XCTAssertEqual(fed?.provider, ProviderID("halo"))
        XCTAssertEqual(world, replay(events, onto: World(at: .distantPast), with: ledger), "a replay skips the absorbed reports too")
    }

    func test_R12_timersThatLoadedArmsRunAfterARestart() async throws {
        let journal = try journal()
        let rearm = scripted { [wake] in $0.kind == .lifecycle(.loaded) ? [.startTimer(wake, .seconds(60))] : [] }
        let crashed = try await started(parts(journal, reduce: rearm))
        await crashed.flush()

        scheduler = ManualScheduler(now: day0.addingTimeInterval(3600))
        var relaunch = parts(journal, reduce: rearm)
        relaunch.newID = Counter(prefix: "second-").next
        let runtime = try await started(relaunch)
        XCTAssertEqual(scheduler.pending, [wake: day0.addingTimeInterval(3660)], "only the live loaded arms a timer, not the replay")

        var patches = runtime.patches().makeAsyncIterator()
        scheduler.advance(by: 60)
        let fired = await patches.applied { $0.hasPrefix("halo/timer/") }
        XCTAssertEqual(fired, "halo/timer/second-4")
    }

    private func firstScan(_ id: String, by provider: FakeProvider) -> Event {
        Event(id: EventID(id), at: day0, provider: provider.id, subject: NodeID("\(provider.id.raw)/scan"), kind: .lifecycle(.caughtUp))
    }
}
