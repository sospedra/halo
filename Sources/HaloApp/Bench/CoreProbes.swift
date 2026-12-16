#if HALO_BENCH
import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem

/// The core's own budgets, in a process that draws nothing: its memory once it holds a busy day,
/// and its CPU while every session idles, then while ten sessions work.
@MainActor enum CoreProbes {
    typealias Result = BenchProbe.Result

    /// The core as the app runs it, without the window: the Claude Code provider on a home folder with the M0
    /// transcripts, the busy day replayed beside it, the process tracker, then the 265 hooks of the M0 day.
    static func memoryAndIdle(_ context: BenchProbe.Context) async throws -> [Result] {
        let home = try BenchHome(context.work.appending(path: "home"))
        let unwritten = try home.layTranscripts(from: context.fixtures, copies: 3, fraction: 0.3)
        let provider = home.provider()
        let replay = FixtureProvider(log: context.fixtures.appending(path: "logs/busy-day.jsonl"), speed: .instant)
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [provider, replay])
        let registry = core.runtime.parts.providers
        let tracker = DarwinProcessTracker { registry.owner(of: $0) != nil }
        try await core.runtime.start()
        let processes = Task { await ProcessFeed(runtime: core.runtime, tracker: tracker).run() }
        try await BenchHome.hook(provider, of: core)
        let client = HookClient(port: provider.hookPort ?? 0, token: BenchHome.token)
        let held = try RecordedHooks.post(context.fixtures.appending(path: "0b/busy-day-hooks.jsonl"), with: client)
        try await Task.sleep(for: .seconds(2))
        let footprint = Measure.footprintMB()
        let nodes = await core.runtime.world.nodes.count
        let idle = try await cpuPercent(over: .seconds(10)) { try await Task.sleep(for: .seconds(10)) }
        let working = try await cpuPercent(over: Work.span) { try await Work(client: client, unwritten: unwritten).run() }
        processes.cancel()
        tracker.stop()
        await core.runtime.stop()
        for request in held { _ = await request.value }
        return [
            Result(name: "core-memory", value: footprint, detail: "physical footprint with \(nodes) nodes, no window"),
            Result(name: "core-cpu-idle", value: idle, detail: "process CPU over 10 s with every session idle"),
            Result(name: "core-cpu-working", value: working, detail: Work.description),
        ]
    }

    private static func cpuPercent(over span: Duration, _ work: () async throws -> Void) async throws -> Double {
        let cpu = Measure.cpuSeconds()
        let start = ContinuousClock.now
        try await work()
        let seconds = Measure.milliseconds(ContinuousClock.now - start) / 1_000
        return (Measure.cpuSeconds() - cpu) / seconds * 100
    }

    /// Ten sessions at the M0 pace of 500 events an hour each: every 0.72 s one session sends a hook and one
    /// transcript grows by a line, in turn.
    struct Work {
        static let span: Duration = .seconds(20)
        static let beat: Duration = .milliseconds(720)
        static let description = "process CPU over 20 s: a hook and a transcript line every 0.72 s, 10 sessions at 500 events an hour"

        let client: HookClient
        let unwritten: [(URL, Data)]

        func run() async throws {
            let sessions = (0..<10).map { HookPayloads(session: String(format: "3e551017-0000-4000-8000-%012d", $0)) }
            let lines = unwritten.map { ($0.0, $0.1.split(separator: UInt8(ascii: "\n"))) }
            let start = ContinuousClock.now
            for beat in 0..<Int(Self.span / Self.beat) {
                let session = sessions[beat % sessions.count]
                _ = try client.post(beat / sessions.count % 2 == 0 ? session.preToolUse(beat / 20) : session.postToolUse(beat / 20))
                try grow(lines[beat % lines.count], line: beat / lines.count)
                try await Task.sleep(until: start + Self.beat * (beat + 1), clock: .continuous)
            }
        }

        private func grow(_ file: (URL, [Data.SubSequence]), line: Int) throws {
            guard file.1.indices.contains(line) else { return }
            let handle = try FileHandle(forWritingTo: file.0)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: file.1[line] + Data("\n".utf8))
        }
    }
}

/// The hooks Claude Code sent during M0, one `{at, via, payload}` per line, posted the way they came:
/// SessionStart through the command route, the rest over HTTP.
enum RecordedHooks {
    /// Posts every hook and returns the PermissionRequests the server holds.
    static func post(_ file: URL, with client: HookClient) throws -> [Task<Int, Never>] {
        let text = try String(contentsOf: file, encoding: .utf8)
        var held: [Task<Int, Never>] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { continue }
            let body = try JSONSerialization.data(withJSONObject: payload)
            switch (object["via"] as? String, payload["hook_event_name"] as? String) {
            case ("command", _): _ = try client.post(body, route: "s", query: HookClient.commandQuery)
            case (_, "PermissionRequest"): held.append(client.postHeld(body))
            default: _ = try client.post(body)
            }
        }
        return held
    }
}
#endif
