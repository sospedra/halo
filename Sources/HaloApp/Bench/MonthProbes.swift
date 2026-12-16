#if HALO_BENCH
import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem

/// The budgets of the stored month: its size on disk, History seeks, and the catch-up after a restart.
@MainActor enum MonthProbes {
    typealias Result = BenchProbe.Result

    static func run(_ context: BenchProbe.Context) async throws -> [Result] {
        let busyDay = try FixtureProvider.load(context.fixtures.appending(path: "logs/busy-day.jsonl"))
        let end = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3_600).rounded(.down) * 3_600)
        let month = BusyMonth(busyDay: busyDay, end: end)
        let file = context.work.appending(path: "month/halo.db")
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        let store = try SQLiteStore(at: file)
        let written = try await month.write(into: store)
        try await store.prune(olderThan: month.start)
        let disk = try megabytes(of: file)
        let recent = try await slowestSeek(store, month, hoursBack: [0, 6, 23])
        let older = try await slowestSeek(store, month, hoursBack: [48, 360, 696])
        let restarts = try await catchUps(context, month: file)
        let shape = "\(written) events, \(month.world.nodes.count) nodes a snapshot"
        return [
            Result(name: "disk-30-days", value: disk, detail: "\(BusyMonth.sessions) sessions × \(Int(BusyMonth.workingHours)) h a day × \(Int(BusyMonth.eventsPerHour)) events an hour: \(shape)"),
            Result(name: "seek-24h", value: recent, detail: "slowest of 3 seeks, each 1 s before a 5-minute snapshot"),
            Result(name: "seek-older", value: older, detail: "slowest of 3 seeks, each 1 s before an hourly snapshot"),
            Result(name: "catch-up", value: restarts.max() ?? .nan, detail: "slowest of \(restarts.count) restarts: " + restarts.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " ms"),
        ]
    }

    /// The database and its WAL and shared-memory files, in MB.
    static func megabytes(of file: URL) throws -> Double {
        let paths = [file.path, file.path + "-wal", file.path + "-shm"]
        let bytes = try paths.filter { FileManager.default.fileExists(atPath: $0) }.reduce(0.0) { total, path in
            total + Double((try FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
        return bytes / 1_048_576
    }

    /// Seeks 1 s before a snapshot, the worst case of its window: everything since the snapshot before replays.
    private static func slowestSeek(_ store: SQLiteStore, _ month: BusyMonth, hoursBack: [Int]) async throws -> Double {
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: store, scheduler: SystemScheduler())
        parts.flushDelay = nil
        let hub = LocalHub(Runtime(parts))
        var slowest = 0.0
        for hours in hoursBack {
            let moment = month.end.addingTimeInterval(-Double(hours) * 3_600 - 1)
            let start = ContinuousClock.now
            _ = try await hub.world(at: moment)
            slowest = max(slowest, Measure.milliseconds(ContinuousClock.now - start))
        }
        return slowest
    }

    /// Each restart runs on its own copy of the month. An earlier run read 70% of the M0 transcripts and kept
    /// their offsets. While Halo was down the sessions wrote the rest. The restart restores the newest snapshot,
    /// replays the 5 minutes after it, reads the new transcript lines from the stored offsets, and goes live.
    private static func catchUps(_ context: BenchProbe.Context, month: URL) async throws -> [Double] {
        var times: [Double] = []
        for run in 0..<3 {
            let folder = context.work.appending(path: "restart-\(run)")
            try? FileManager.default.removeItem(at: folder)
            let home = try BenchHome(folder.appending(path: "home"))
            let rest = try home.layTranscripts(from: context.fixtures, copies: 3, fraction: 0.7)
            try await readOnce(home, store: folder.appending(path: "before.db"))
            for (file, lines) in rest { try append(lines, to: file) }
            let store = folder.appending(path: "halo.db")
            for suffix in ["", "-wal"] where FileManager.default.fileExists(atPath: month.path + suffix) {
                try FileManager.default.copyItem(at: URL(filePath: month.path + suffix), to: URL(filePath: store.path + suffix))
            }
            times.append(try await restart(home, store: store))
        }
        return times
    }

    private static func readOnce(_ home: BenchHome, store: URL) async throws {
        let core = try BenchCore(store: store, providers: [home.provider()])
        try await core.runtime.start()
        try await Measure.wait(for: "the first scan") { await core.isLive() }
        await core.runtime.stop()
    }

    private static func restart(_ home: BenchHome, store: URL) async throws -> Double {
        let core = try BenchCore(store: store, providers: [home.provider()])
        let start = ContinuousClock.now
        try await core.runtime.start()
        try await Measure.wait(for: "a live core") { await core.isLive() }
        let took = Measure.milliseconds(ContinuousClock.now - start)
        await core.runtime.stop()
        return took
    }

    private static func append(_ data: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }
}
#endif
