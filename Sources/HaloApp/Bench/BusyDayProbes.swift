#if HALO_BENCH
import AppKit
import Foundation
import HaloClaudeCode
import HaloKit
import HaloRuntime
import HaloSystem
import HaloUI
import SwiftUI

/// The budgets of a normal working day: 40 live sessions that start 20 short processes a second for 60 s and send
/// their hooks, with 300 old sessions in the store. The core alone, then the app with its window, then with the
/// window hidden. CPU is the process CPU time over the wall time.
@MainActor enum BusyDayProbes {
    typealias Result = BenchProbe.Result

    static func core(_ context: BenchProbe.Context) async throws -> [Result] {
        let day = try await BusyDay(context)
        let load = try await day.run()
        await day.stop()
        return [Result(name: "busy-day-core", value: load.cpu, detail: load.detail)]
    }

    static func visible(_ context: BenchProbe.Context) async throws -> [Result] {
        let day = try await BusyDay(context)
        let window = await BusyWindow(core: day.core)
        let load = try await day.run()
        let frames = window.scene.frameCount
        window.close()
        await day.stop()
        return [Result(name: "busy-day", value: load.cpu, detail: "window visible, \(frames) frames. \(load.detail)")]
    }

    static func hidden(_ context: BenchProbe.Context) async throws -> [Result] {
        let day = try await BusyDay(context)
        let window = await BusyWindow(core: day.core)
        window.hide()
        try await Task.sleep(for: .seconds(1))
        let before = window.scene.frameCount
        let load = try await day.run()
        let frames = window.scene.frameCount - before
        window.close()
        await day.stop()
        return [
            Result(name: "hidden-cpu", value: load.cpu, detail: "window hidden. \(load.detail)"),
            Result(name: "hidden-frames", value: Double(frames), detail: "frames in \(Int(BusyDay.span / .seconds(1))) s with the window hidden"),
        ]
    }
}

/// The busy day on the real core: the Claude Code provider on a made-up home folder, the process tracker and
/// the process feed, as the app wires them.
@MainActor struct BusyDay {
    static let sessions = 40
    /// Each of the three M0 transcripts, this many times: 300 old sessions.
    static let oldCopies = 100
    static let span: Duration = .seconds(60)
    static let startsPerSecond = 20
    /// A hook every 500 ms, in turn: the pace of the audit's day without its process events.
    static let hookEvery = 10

    struct Load {
        let cpu: Double
        let detail: String
    }

    let core: BenchCore
    private let client: HookClient
    private let churn: ChurnSessions
    private let tracker: DarwinProcessTracker
    private let processes: Task<Void, Never>

    /// Starts the core, waits for its first scan, hooks it, and brings the live sessions up.
    init(_ context: BenchProbe.Context) async throws {
        let home = try BenchHome(context.work.appending(path: "home"))
        _ = try home.layTranscripts(from: context.fixtures, copies: Self.oldCopies, fraction: 1)
        let provider = home.provider()
        core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [provider])
        let registry = core.runtime.parts.providers
        tracker = DarwinProcessTracker { registry.owner(of: $0) != nil }
        try await core.runtime.start()
        let runtime = core.runtime
        let tracker = tracker
        processes = Task { await ProcessFeed(runtime: runtime, tracker: tracker).run() }
        try await BenchHome.hook(provider, of: core)
        client = HookClient(port: provider.hookPort ?? 0, token: BenchHome.token)
        churn = try ChurnSessions(home: home, count: Self.sessions)
        try churn.announce(with: client, home: home)
        try await Measure.wait(for: "\(Self.sessions) live sessions") { await Self.liveSessions(of: runtime) >= Self.sessions }
        try await Task.sleep(for: .seconds(4))
    }

    private static func liveSessions(of runtime: Runtime) async -> Int {
        WorldFacts(await runtime.world, looks: ChartLooks()).liveSessions.count
    }

    /// 60 s of the day: a short process every 50 ms and a hook every 500 ms, each from the next session.
    func run() async throws -> Load {
        let nodesBefore = await core.runtime.world.nodes.count
        let from = Date()
        let cpu = Measure.cpuSeconds()
        let start = ContinuousClock.now
        let beat = Duration.seconds(1) / Self.startsPerSecond
        let beats = Int(Self.span / beat)
        for count in 0..<beats {
            churn.startProcess(in: count)
            if count % Self.hookEvery == 0 { try hook(count / Self.hookEvery) }
            try await Task.sleep(until: start + beat * (count + 1), clock: .continuous)
        }
        let seconds = Measure.milliseconds(ContinuousClock.now - start) / 1_000
        let percent = (Measure.cpuSeconds() - cpu) / seconds * 100
        let stored = try await core.hub.events(in: DateInterval(start: from, end: Date()), about: nil)
        let nodesAfter = await core.runtime.world.nodes.count
        Self.log(stored)
        let timers = stored.filter { $0.kind.name == "timer" }.count
        let detail = "process CPU over \(Int(seconds)) s: \(beats) process starts and \(beats / Self.hookEvery) hooks from \(Self.sessions) live sessions, "
            + "\(Self.oldCopies * 3) old sessions. Stored \(stored.count) events, \(timers) of them timers. World \(nodesBefore) to \(nodesAfter) nodes"
        return Load(cpu: percent, detail: detail)
    }

    /// The session's next tool call starts, or the one before it ends.
    private func hook(_ count: Int) throws {
        let session = churn.live[count % churn.live.count].payloads
        let call = count / churn.live.count
        _ = try client.post(call % 2 == 0 ? session.preToolUse(call / 2) : session.postToolUse(call / 2))
    }

    /// What the store took during the load, by kind, and its timers by chart and name. It goes to the probes' log.
    private static func log(_ events: [Event]) {
        let kinds = Dictionary(grouping: events) { event -> String in
            guard case .timer(let id) = event.kind else { return event.kind.name }
            return "timer \(id.chart) \(id.name)"
        }
        let lines = kinds.map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
        FileHandle.standardError.write(Data("busy day stored: \(lines)\n".utf8))
    }

    func stop() async {
        churn.stop()
        processes.cancel()
        tracker.stop()
        await core.runtime.stop()
    }
}

/// The app's window on the probe's core: the graph and the toolbar on screen, fed from the hub as the shell feeds them.
@MainActor final class BusyWindow {
    let scene: GraphScene
    let model: ShellModel
    private let window: NSWindow
    private let following: Task<Void, Never>

    init(core: BenchCore) async {
        let looks = ShellLooks()
        let scene = GraphScene(size: GraphProbes.board, looks: looks)
        let model = ShellModel(looks: looks)
        let feed = HubFeed(scene: scene, model: model, hub: core.hub)
        NSApplication.shared.setActivationPolicy(.accessory)
        window = NSWindow(contentRect: CGRect(origin: .zero, size: GraphProbes.board), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ZStack {
            GraphView(scene: scene)
            Toolbar(model: model) { _ in }
        })
        window.center()
        window.orderFrontRegardless()
        await feed.load()
        following = Task { await feed.follow() }
        self.scene = scene
        self.model = model
    }

    func hide() {
        window.orderOut(nil)
    }

    func close() {
        following.cancel()
        window.close()
    }
}
#endif
