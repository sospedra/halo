import HaloKit
import HaloUI
import XCTest

/// The performance budgets of the graph: event to pixel, a still graph, and the frame at 1,000 nodes.
@MainActor final class BudgetTests: XCTestCase {
    private let clock = ContinuousClock()

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Patches of the fixture stream reach the hub's surface every 16 ms. A frame loop at 120 Hz renders
    /// while the scene's gate is open. Each patch counts from the moment the hub hands it over to the end
    /// of the GPU work of the first frame drawn after the scene applied it.
    func test_R1_eventToPixelWithinBudget() async throws {
        #if DEBUG
        throw XCTSkip("The 50 ms budget is measured in release builds only.")
        #endif
        let world = try Scenes.world("busy")
        let stream = try ReplayHub.load(Checkout.fixtures.appending(path: "1d/busy-patches.jsonl"))
        let scene = GraphScene(size: Scenes.board, looks: ChartLooks())
        scene.options = .board
        let headless = try XCTUnwrap(Headless(scene: scene, scale: 2))
        let hub = ReplayHub(start: world, stream: stream, gap: .milliseconds(16))
        let feed = GraphFeed(scene: scene, hub: hub)
        let feeding = Task { await feed.run() }
        defer { feeding.cancel() }
        let latencies = try await measure(scene, headless, hub)
        let sorted = latencies.sorted()
        let p50 = sorted[sorted.count / 2]
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("EVENT_TO_PIXEL count=\(sorted.count) p50_ms=\(p50 * 1000) p95_ms=\(p95 * 1000) max_ms=\((sorted.last ?? 0) * 1000)")
        XCTAssertEqual(latencies.count, stream.count)
        XCTAssertLessThanOrEqual(p95, 0.050)
    }

    private func measure(_ scene: GraphScene, _ headless: Headless, _ hub: ReplayHub) async throws -> [Double] {
        let count = hub.stream.count
        var latencies: [Double] = []
        let start = clock.now
        var tick = 0
        while scene.patchCount < count || latencies.count < count, clock.now - start < .seconds(30) {
            let applied = scene.patchCount
            if scene.gate.isOpen { headless.frame(at: Double(tick) / 120) }
            let shown = clock.now
            for index in latencies.count..<applied {
                guard let sent = hub.sent(index) else { break }
                latencies.append(seconds(shown - sent))
            }
            tick += 1
            try await Task.sleep(until: start + .microseconds(tick * 8_333), clock: .continuous)
        }
        return latencies
    }

    /// With Reduce Motion nothing in the busy world turns, breathes or orbits. Once the layout rests,
    /// the scene closes its gate, the view pauses, and no frame draws until the next patch.
    func test_R14_stillGraphDrawsNoFrames() async throws {
        var options = GraphOptions.board
        options.reduceMotion = true
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world, options: options, background: true)
        let headless = try XCTUnwrap(Headless(scene: scene))
        let start = clock.now
        var tick = 0
        while scene.gate.isOpen, clock.now - start < .seconds(20) {
            headless.frame(at: Double(tick) / 120)
            tick += 1
            try await Task.sleep(for: .milliseconds(8))
        }
        XCTAssertFalse(scene.gate.isOpen, "the scene still asks for frames")
        XCTAssertTrue(scene.layout.current().asleep, "the simulation still runs")
        let view = GraphSKView(frame: CGRect(origin: .zero, size: Scenes.board))
        view.host(scene)
        XCTAssertTrue(view.isPaused)
        let frames = scene.frameCount
        for _ in 0..<120 {
            if scene.gate.isOpen { headless.frame(at: Double(tick) / 120) }
            tick += 1
            try await Task.sleep(for: .milliseconds(8))
        }
        XCTAssertEqual(scene.frameCount, frames, "a still graph drew a frame")
        var node = try XCTUnwrap(world.nodes.values.first { $0.name == "migrations" })
        node.facts.cost = 0.5
        var patch = WorldPatch(at: world.at.addingTimeInterval(1))
        patch.nodes = [node]
        scene.apply(patch)
        XCTAssertTrue(scene.gate.isOpen)
        XCTAssertFalse(view.isPaused, "a patch wakes the view")
    }

    /// A graph of 1,000 nodes: 50 working sessions that each own subagents, processes, a connection and a file.
    /// Every frame updates, encodes and waits for the GPU. p95 must fit 120 fps, 8.3 ms. Release builds only:
    /// a debug build measures the debug compiler, not the graph.
    func test_R1_thousandNodesHoldTheFrameBudget() throws {
        #if DEBUG
        throw XCTSkip("Run with -c release: swift test -c release --filter test_R1_thousandNodesHoldTheFrameBudget")
        #else
        let world = Synthetic.world(sessions: 50, perSession: 19)
        XCTAssertEqual(world.nodes.count, 1_000)
        let scene = GraphScene(size: Scenes.board, looks: ChartLooks(), layout: ForceLayout(runsInBackground: false))
        scene.options = .board
        scene.show(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene, scale: 2))
        headless.frame(at: 0)
        scene.fit(animated: false)
        var times: [Double] = []
        for tick in 1...360 {
            scene.layout.advance(ticks: 1)
            times.append(headless.frame(at: Double(tick) / 120))
        }
        let sorted = times.dropFirst(60).sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("FRAME_1000 p50_ms=\(sorted[sorted.count / 2] * 1000) p95_ms=\(p95 * 1000)")
        XCTAssertLessThanOrEqual(p95, 1.0 / 120)
        #endif
    }
}
