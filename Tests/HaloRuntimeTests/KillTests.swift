import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// M2: kill the process during a replay. After relaunch the World is the same.
///
/// The test runs twice. The parent starts this test binary again as a child process, with the database
/// path in its environment. The child replays busy-day through FixtureProvider, with the real 100 ms flush
/// and a snapshot timer every 400 ms. The parent kills it with SIGKILL once a third of the replay is stored,
/// with events after the newest snapshot. Then it reopens the database.
final class KillTests: XCTestCase {
    private static let childKey = "HALO_KILL_CHILD"
    private static let busyDay = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Fixtures/logs/busy-day.jsonl").standardized

    func test_R12_killDuringReplayKeepsTheWorld() async throws {
        if let path = ProcessInfo.processInfo.environment[Self.childKey] {
            return try await replayUntilKilled(into: URL(filePath: path))
        }
        try await killAChildMidReplayThenRelaunch()
    }

    // MARK: - Parent

    private func killAChildMidReplayThenRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "halo-kill-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "halo.db")
        let watcher = try SQLiteStore(at: file)
        let plan = try FixtureProvider.load(Self.busyDay).map(\.id)

        let child = try launchChild(file)
        let midway = try await waitForMidReplay(of: child, watcher, plan: Set(plan))
        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        XCTAssertTrue(midway, "the child never stored a third of the replay with events after a snapshot")
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)

        let store = try SQLiteStore(at: file)
        let flushed = try await store.events(after: nil, limit: .max)
        assertKilledMidReplay(flushed, plan)
        try await assertReopenedWorldIsTheWorldOfTheFlushedEvents(store, flushed)
        try await assertRelaunchedRuntimeKeepsTheWorld(store)
    }

    private func launchChild(_ file: URL) throws -> Process {
        let child = Process()
        child.executableURL = URL(filePath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "HaloRuntimeTests.KillTests/test_R12_killDuringReplayKeepsTheWorld", Bundle(for: Self.self).bundlePath]
        child.environment = ProcessInfo.processInfo.environment.merging([Self.childKey: file.path]) { $1 }
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        return child
    }

    /// Polls the log until a third of the replay is stored, with events after the newest snapshot.
    /// The clock here only bounds the wait. No assertion depends on when the kill lands.
    private func waitForMidReplay(of child: Process, _ store: SQLiteStore, plan: Set<EventID>) async throws -> Bool {
        let watchdog = Date().addingTimeInterval(60)
        while child.isRunning, Date() < watchdog {
            let replayed = try await store.events(after: nil, limit: .max).filter { plan.contains($0.id) }.count
            let point = try await store.restorePoint()
            if point.world != nil, !point.events.isEmpty, replayed * 3 >= plan.count { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    private func assertKilledMidReplay(_ flushed: [Event], _ plan: [EventID]) {
        let replayed = flushed.map(\.id).filter(Set(plan).contains)
        XCTAssertLessThan(replayed.count, plan.count, "the child finished the replay before the kill")
        XCTAssertEqual(replayed, Array(plan.prefix(replayed.count)), "the log lost or reordered a replayed event")
    }

    /// The newest snapshot and the events stored after it give the World of every flushed event.
    private func assertReopenedWorldIsTheWorldOfTheFlushedEvents(_ store: SQLiteStore, _ flushed: [Event]) async throws {
        let point = try await store.restorePoint()
        let snapshot = try XCTUnwrap(point.world)
        let snapshotIDs = Set(Tally.ids(of: snapshot))
        XCTAssertTrue(snapshotIDs.isSubset(of: Set(flushed.map(\.id.raw))), "a snapshot holds an event the log lost")
        let reopened = replay(point.events, onto: snapshot, with: tally)
        XCTAssertEqual(reopened, replay(flushed, onto: World(at: .distantPast), with: tally))
    }

    /// A runtime started on the reopened log goes on from the same World, and stays equal to its log.
    private func assertRelaunchedRuntimeKeepsTheWorld(_ store: SQLiteStore) async throws {
        let runtime = Runtime(Runtime.Parts(reduce: tally, journal: store, scheduler: ManualScheduler(now: day0)))
        try await runtime.start()
        await runtime.stop()
        let world = await runtime.world
        let all = try await store.events(after: nil, limit: .max)
        XCTAssertEqual(world, replay(all, onto: World(at: .distantPast), with: tally))
    }

    // MARK: - Child

    private func replayUntilKilled(into file: URL) async throws {
        var parts = Runtime.Parts(reduce: tally, journal: try SQLiteStore(at: file), scheduler: ManualScheduler(now: day0))
        parts.providers = ProviderRegistry([FixtureProvider(log: Self.busyDay, speed: .times(7_200))])
        let runtime = Runtime(parts)
        try await runtime.start()
        for tick in 1...100 {
            try await Task.sleep(for: .milliseconds(400))
            await runtime.feed(snapshotTimer(tick))
        }
    }

    private func snapshotTimer(_ tick: Int) -> Event {
        let timer = TimerID(chart: "core", instance: "core", name: "snapshot")
        return Event(id: EventID("tick-\(tick)"), at: day0, provider: ProviderID("halo"), subject: NodeID("halo/core"), kind: .timer(timer))
    }
}
