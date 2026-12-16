import Foundation
import HaloKit
import HaloRuntime
import XCTest

final class RuntimeTests: RuntimeTestCase {
    /// A runtime with no provider takes launched, loaded and caughtUp at start.
    private let booted = ["halo/lifecycle/1", "halo/lifecycle/2", "halo/lifecycle/3"]

    func test_startWithNoProviderTakesLaunchedLoadedThenCaughtUp() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))
        await runtime.flush()

        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.kind), [.lifecycle(.launched), .lifecycle(.loaded), .lifecycle(.caughtUp)])
        XCTAssertEqual(Set(events.map(\.subject)), [NodeID("halo/core")])
        XCTAssertEqual(Set(events.map(\.provider)), [ProviderID("halo")])
        XCTAssertEqual(Set(events.map(\.at)), [day0])
    }

    func test_eventsReachReduceInArrivalOrderAndPublishTheirPatches() async throws {
        let runtime = try await started(parts(try journal()))
        var patches = runtime.patches().makeAsyncIterator()

        for id in ["e1", "e2", "e3"] { await runtime.feed(event(id)) }
        let world = await runtime.world
        XCTAssertEqual(Tally.ids(of: world), booted + ["e1", "e2", "e3"])
        let published = [await patches.applied { _ in true }, await patches.applied { _ in true }, await patches.applied { _ in true }]
        XCTAssertEqual(published, ["e1", "e2", "e3"])
    }

    func test_providerEventsFlowIntoTheLoop() async throws {
        var parts = parts(try journal())
        let provider = FakeProvider("fake")
        parts.providers = ProviderRegistry([provider])
        let runtime = try await started(parts)
        var patches = runtime.patches().makeAsyncIterator()

        provider.outbox.yield(event("from-provider"))
        let applied = await patches.applied { $0 == "from-provider" }
        XCTAssertEqual(applied, "from-provider")
    }

    func test_anEventWhoseIDIsKnownAppliesOnce() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))

        await runtime.feed(event("e1"))
        await runtime.feed(event("e1"))
        await runtime.flush()
        await runtime.feed(event("e1", at: minutes(5)))
        let world = await runtime.world
        XCTAssertEqual(Tally.ids(of: world), booted + ["e1"])
        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.id.raw), booted + ["e1"])
    }

    func test_persistedEventsWaitForTheFlushAndGoInOneTransaction() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))

        for id in ["e1", "e2", "e3"] { await runtime.feed(event(id)) }
        let before = await journal.batches
        XCTAssertEqual(before, [])
        await runtime.flush()
        let after = await journal.batches
        XCTAssertEqual(after.map { $0.map(\.raw) }, [booted + ["e1", "e2", "e3"]])
    }

    func test_eventsOfAFailedFlushStayQueuedForTheNext() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))
        await journal.setFailsAppends(true)

        await runtime.feed(event("e1"))
        let failed = await runtime.flush()
        XCTAssertFalse(failed)
        await journal.setFailsAppends(false)
        let written = await runtime.flush()
        XCTAssertTrue(written)
        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.id.raw), booted + ["e1"])
    }

    func test_coreSnapshotTimerSavesTheWorldWithEveryEventBeforeIt() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))

        await runtime.feed(event("e1"))
        await runtime.feed(event("tick", .timer(TimerID(chart: "core", instance: "core", name: "snapshot"))))
        let world = await runtime.world
        let point = try await journal.restorePoint()
        XCTAssertEqual(point.world, world)
        XCTAssertEqual(point.events, [])
    }

    func test_noSnapshotIsSavedWhileTheFlushFails() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))
        await journal.setFailsAppends(true)

        await runtime.feed(event("tick", .timer(TimerID(chart: "core", instance: "core", name: "snapshot"))))
        let snapshots = await journal.snapshots
        XCTAssertEqual(snapshots, 0)
    }

    func test_coreSweepTimerPrunesEventsOlderThan30Days() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal))
        let now = day0.addingTimeInterval(40 * 86_400)

        await runtime.feed(event("old", at: day0.addingTimeInterval(9 * 86_400)))
        await runtime.feed(event("recent", at: day0.addingTimeInterval(39 * 86_400)))
        await runtime.feed(event("sweep", at: now, .timer(TimerID(chart: "core", instance: "core", name: "sweep"))))
        await runtime.flush()

        let prunes = await journal.prunes
        XCTAssertEqual(prunes, [day0.addingTimeInterval(10 * 86_400)])
        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.id.raw), ["recent", "sweep"])
    }

    func test_stopDrainsTheCommandsInFlightThenSavesTheWholeWorld() async throws {
        let journal = try journal()
        var parts = parts(journal, reduce: scripted { event in
            event.kind == .lifecycle(.quitRequested) ? [.command(ProviderID("fake"), .ownNotifications(false))] : []
        })
        parts.providers = ProviderRegistry([FakeProvider("fake")])
        let runtime = try await started(parts)

        await runtime.stop()
        let world = await runtime.world
        let lifecycle = ["halo/lifecycle/1", "halo/lifecycle/2", "halo/lifecycle/3", "halo/commandEnded/4", "halo/lifecycle/5"]
        XCTAssertEqual(Tally.ids(of: world), lifecycle)
        let point = try await journal.restorePoint()
        XCTAssertEqual(point.world, world)
        XCTAssertEqual(point.events, [])
        let events = try await stored(journal)
        XCTAssertEqual(events.map(\.kind).last, .lifecycle(.drained))
    }

    func test_aStoppedRuntimeTakesNoEvent() async throws {
        let runtime = try await started(parts(try journal()))
        await runtime.stop()

        let taken = await runtime.feed(event("late"))
        XCTAssertFalse(taken)
        let world = await runtime.world
        XCTAssertFalse(Tally.ids(of: world).contains("late"))
    }

    func test_R12_startRestoresTheSnapshotAndEveryEventStoredAfterIt() async throws {
        let journal = try journal()
        let first = try await started(parts(journal))
        await first.feed(event("e1"))
        await first.feed(event("tick", .timer(TimerID(chart: "core", instance: "core", name: "snapshot"))))
        await first.feed(event("e2"))
        await first.feed(event("backfill", at: day0.addingTimeInterval(-60)))
        await first.flush()
        let beforeCrash = await first.world

        var relaunch = parts(journal)
        relaunch.newID = Counter(prefix: "second-").next
        let second = Runtime(relaunch)
        try await second.start()
        await second.flush()
        let restarted = await second.world
        XCTAssertEqual(Tally.ids(of: restarted), Tally.ids(of: beforeCrash) + ["halo/lifecycle/second-1", "halo/lifecycle/second-2", "halo/lifecycle/second-3"])
        let events = try await stored(journal)
        XCTAssertEqual(restarted, replay(events, onto: World(at: .distantPast), with: ledger))
    }
}
