#if HALO_BENCH
import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloUI

/// The graph's budgets: the frame at 1,000 and 5,000 nodes, provider event to pixel, and a still graph.
@MainActor enum GraphProbes {
    typealias Result = BenchProbe.Result

    /// A 14-inch MacBook Pro screen, in points. Frames render at 2x, as on its Retina display.
    static let board = CGSize(width: 1440, height: 900)

    /// Every frame of a moving graph updates the scene, encodes it and waits for the GPU. The layout ticks
    /// between frames, outside the timing, as the window's simulation runs on its own task. The graph draws
    /// the most it can and moves, in lively motion, so the budget holds for the heaviest settings.
    static func frames(_ context: BenchProbe.Context, sessions: Int) async throws -> [Result] {
        let world = SyntheticGraph.world(sessions: sessions)
        let scene = GraphScene(size: board, looks: ChartLooks(), layout: ForceLayout(runsInBackground: false))
        scene.options = SceneProbes.everything(.lively)
        scene.show(world)
        scene.layout.settle(limit: 600)
        let offscreen = try Offscreen(scene: scene, scale: 2)
        offscreen.frame(at: 0)
        scene.fit(animated: false)
        var frames: [Double] = []
        var ticks: [Double] = []
        for tick in 1...420 {
            let start = ContinuousClock.now
            scene.layout.advance(ticks: 1)
            ticks.append(Measure.milliseconds(ContinuousClock.now - start))
            frames.append(offscreen.frame(at: Double(tick) / 120))
        }
        let measured = Array(frames.dropFirst(60))
        let detail = String(format: "%d nodes at 2x, zoom %.2f, ", world.nodes.count, scene.pose.zoom) + "\(Measure.summary(measured)), layout tick p95 "
            + String(format: "%.1f ms", Measure.percentile(ticks, 0.95))
        return [Result(name: "frames-\(world.nodes.count)", value: Measure.percentile(measured, 0.95), detail: detail)]
    }

    /// The busy day through the whole core: a provider hands over one event every 16 ms, the runtime reduces
    /// and stores it, the hub publishes the patch, the window's feed applies it, and a 120 Hz frame loop draws.
    /// Each event counts from its hand-over to the end of the GPU work of the first frame after its patch.
    static func eventToPixel(_ context: BenchProbe.Context) async throws -> [Result] {
        let log = try FixtureProvider.load(context.fixtures.appending(path: "logs/busy-day.jsonl"))
        let paced = PacedProvider(log, gap: .milliseconds(16))
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [paced])
        let window = try await BenchWindow(core: core)
        var waiting: [Int] = []
        var latencies: [Double] = []
        window.feed.onPatch = { patch in if let index = paced.index(of: patch.at) { waiting.append(index) } }
        window.loop.onFrame = { shown in
            latencies += waiting.compactMap { paced.sent($0).map { Measure.milliseconds(shown - $0) } }
            waiting = []
        }
        window.follow()
        paced.begin()
        try await Measure.wait(for: "every event drawn") { paced.isDone && latencies.count >= paced.count }
        await window.stop()
        return [Result(name: "event-to-pixel", value: Measure.percentile(latencies, 0.95), detail: "busy day, \(Measure.summary(latencies))")]
    }

    /// The busy day loaded through the core with Reduce Motion, so nothing turns, breathes or orbits.
    /// Once the graph is still for 1 s, the probe counts frames and process CPU for 5 s, with the clock held.
    static func still(_ context: BenchProbe.Context) async throws -> [Result] {
        let file = context.fixtures.appending(path: "logs/busy-day.jsonl")
        let last = try FixtureProvider.load(file).last?.at
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [FixtureProvider(log: file, speed: .instant)])
        var options = GraphOptions()
        options.reduceMotion = true
        let window = try await BenchWindow(core: core, options: options)
        var loaded = false
        window.feed.onPatch = { patch in if patch.at == last { loaded = true } }
        window.follow()
        try await Measure.wait(for: "the busy day") { loaded }
        // The clock holds, so no waiting caption turns over during the count. A caption that changes is a change.
        let held = Date()
        window.scene.wallClock = { held }
        // Still means the gate shut, the layout asleep, no frame drawn for 1 s and no patch for 3 s. The core's
        // own timers fire about 2 s after the log, each with a patch stamped by the wall clock. Such a patch moves
        // the World's time, so the captions and the activity bars count on: that is a change, not a still graph.
        var seen = (frames: window.scene.frameCount, patches: window.scene.patchCount)
        var quietSince = ContinuousClock.now
        var patchedAt = ContinuousClock.now
        try await Measure.wait(for: "a still graph", limit: .seconds(60)) {
            let scene = window.scene
            if scene.patchCount != seen.patches { patchedAt = ContinuousClock.now }
            if scene.frameCount != seen.frames || scene.gate.isOpen || !scene.layout.current().asleep { quietSince = ContinuousClock.now }
            seen = (scene.frameCount, scene.patchCount)
            return ContinuousClock.now - quietSince >= .seconds(1) && ContinuousClock.now - patchedAt >= .seconds(3)
        }
        let frames = window.scene.frameCount
        let patches = window.scene.patchCount
        let cpu = Measure.cpuSeconds()
        let start = ContinuousClock.now
        // The gate's own callback counts what reopened it, so the count costs no CPU while the graph is still.
        var opens = 0
        let loop = window.scene.gate.onChange
        window.scene.gate.onChange = { open in
            if open { opens += 1 }
            loop?(open)
        }
        try await Task.sleep(for: .seconds(5))
        window.scene.gate.onChange = loop
        let seconds = Measure.milliseconds(ContinuousClock.now - start) / 1_000
        let drawn = window.scene.frameCount - frames
        let percent = (Measure.cpuSeconds() - cpu) / seconds * 100
        await window.stop()
        return [
            Result(
                name: "still-frames", value: Double(drawn),
                detail: "frames in \(Int(seconds)) s once the graph was still for 1 s and no patch came for 3 s, clock held. Meanwhile \(window.scene.patchCount - patches) patches and \(opens) gate opens"
            ),
            Result(name: "still-cpu", value: percent, detail: String(format: "process CPU over %.0f s, window, core and layout", seconds)),
        ]
    }
}

/// The window's part of a probe: the scene and the model fed from the hub, and a frame loop that draws offscreen.
@MainActor final class BenchWindow {
    let core: BenchCore
    let scene: GraphScene
    let feed: HubFeed
    let loop: FrameLoop
    private var following: Task<Void, Never>?

    init(core: BenchCore, options: GraphOptions = GraphOptions()) async throws {
        let looks = ShellLooks()
        self.core = core
        scene = GraphScene(size: GraphProbes.board, looks: looks)
        scene.options = options
        feed = HubFeed(scene: scene, model: ShellModel(looks: looks), hub: core.hub)
        loop = FrameLoop(scene: scene, offscreen: try Offscreen(scene: scene, scale: 2))
        try await core.runtime.start()
        await feed.load()
    }

    func follow() {
        let feed = feed
        following = Task { await feed.follow() }
        loop.start()
    }

    func stop() async {
        loop.stop()
        following?.cancel()
        await core.runtime.stop()
    }
}

/// A provider that hands over the events of a log at a steady pace once told to begin. Each event gets its own
/// time, one millisecond after the one before, so a patch names the event it came from.
final class PacedProvider: AgentProvider, @unchecked Sendable {
    let id = ProviderID("fixture")
    let displayName = "Paced replay"
    let capabilities: Capabilities = []
    let gap: Duration
    private let log: [Event]
    private let base: Date
    private let lock = NSLock()
    private var handed: [ContinuousClock.Instant] = []
    private let (go, opens) = AsyncStream.makeStream(of: Void.self)

    init(_ events: [Event], gap: Duration) {
        let base = Date()
        self.gap = gap
        self.base = base
        log = events.enumerated().map { index, event in
            Event(id: event.id, at: base.addingTimeInterval(Double(index) / 1_000), provider: event.provider, subject: event.subject, kind: event.kind)
        }
    }

    var count: Int { log.count }
    var isDone: Bool { lock.withLock { handed.count == log.count } }

    func index(of moment: Date) -> Int? {
        let index = Int((moment.timeIntervalSince(base) * 1_000).rounded())
        return log.indices.contains(index) && log[index].at == moment ? index : nil
    }

    func sent(_ index: Int) -> ContinuousClock.Instant? {
        lock.withLock { handed.indices.contains(index) ? handed[index] : nil }
    }

    func begin() {
        opens.yield()
        opens.finish()
    }

    func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task {
                for await _ in go { break }
                for event in log {
                    try? await Task.sleep(for: gap)
                    lock.withLock { handed.append(.now) }
                    continuation.yield(event)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func perform(_ command: Command) async -> CommandResult { .unsupported }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func owner(of process: ProcessSighting) -> NodeID? { nil }
    func setupSteps() async -> [SetupStep] { [] }
    func apply(_ step: SetupStep) async throws {}
    func health() async -> [Check] { [] }
}
#endif
