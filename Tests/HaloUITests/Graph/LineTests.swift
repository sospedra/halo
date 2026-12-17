import HaloKit
import HaloUI
import XCTest

/// The four lines, their weight, the swell and the failed delivery.
@MainActor final class LineTests: XCTestCase {
    private var world: World!

    override func setUp() async throws {
        world = try Scenes.world("busy")
    }

    private func edge(_ from: String, _ to: String) throws -> Edge {
        let a = try XCTUnwrap(world.nodes.values.first { $0.name == from })
        let b = try XCTUnwrap(world.nodes.values.first { $0.name == to })
        return try XCTUnwrap(world.edges.values.first { $0.from == a.id && $0.to == b.id })
    }

    func test_R8_eachEdgeKindDrawsItsLine() throws {
        let scene = Scenes.scene(world)
        let owns = try XCTUnwrap(scene.line(of: try edge("web-perf", "next dev").id))
        XCTAssertEqual(owns.pattern, .solid)
        XCTAssertEqual(owns.start, Finish.sierra.tones.mutedLight)
        let uses = try XCTUnwrap(scene.line(of: try edge("wishlist-sync", "supabase").id))
        XCTAssertEqual(uses.pattern, .dotted)
        let talks = try XCTUnwrap(scene.line(of: try edge("halo-core", "web-perf").id))
        XCTAssertEqual(talks.bow, 0.12)
        XCTAssertEqual(talks.start, Finish.lavender.tones.light)
        XCTAssertEqual(talks.end, Finish.sierra.tones.light)
    }

    func test_R8_everyLineGrowsWithTraffic() throws {
        let scene = Scenes.scene(world)
        let busy = try edge("halo-core", "web-perf")
        let quiet = try edge("pr-watch", "web-perf")
        let thick = try XCTUnwrap(scene.line(of: busy.id))
        let thin = try XCTUnwrap(scene.line(of: quiet.id))
        XCTAssertEqual(thick.width, LineMetrics.width(volume: busy.volume), accuracy: 1e-9)
        XCTAssertEqual(thick.opacity, LineMetrics.opacity(volume: busy.volume), accuracy: 1e-9)
        XCTAssertGreaterThan(thick.width, thin.width)
    }

    func test_R8_failedDeliveryTurnsTheLineRedAndDashed() throws {
        let scene = Scenes.scene(world)
        let refused = try XCTUnwrap(scene.line(of: try edge("wishlist-sync", "migrations").id))
        XCTAssertEqual(refused.start, Tokens.State.error)
        XCTAssertEqual(refused.pattern, .dashed)
        XCTAssertTrue(refused.badge)
        XCTAssertFalse(try XCTUnwrap(scene.line(of: try edge("halo-core", "web-perf").id)).badge)
    }

    func test_R8_theSwellRunsFromSenderToReceiverIn600ms() throws {
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        let id = try edge("halo-core", "web-perf").id
        var positions: [Double] = []
        for time in stride(from: 0.0, through: 0.5, by: 0.1) {
            headless.frame(at: time)
            positions.append(try XCTUnwrap(scene.swell(of: id)).position)
        }
        XCTAssertEqual(positions, positions.sorted())
        XCTAssertEqual(positions[3], Curve.easeInOut.value(0.5), accuracy: 1e-6)
        XCTAssertEqual(scene.swell(of: id)?.gain, LineMetrics.swellGain)
        headless.frame(at: 0.7)
        XCTAssertNil(scene.swell(of: id))
    }

    func test_R8_deliveredLightsTheReceiverOnce() throws {
        let scene = Scenes.scene(world)
        let headless = try XCTUnwrap(Headless(scene: scene))
        var talk = try edge("halo-core", "web-perf")
        headless.frame(at: 0)
        headless.frame(at: 1)
        let resting = try XCTUnwrap(scene.glow(of: talk.to))
        talk.state = "delivered"
        var patch = WorldPatch(at: world.at.addingTimeInterval(1))
        patch.edges = [talk]
        scene.apply(patch)
        headless.frame(at: 1.1)
        headless.frame(at: 1.25)
        XCTAssertGreaterThan(try XCTUnwrap(scene.glow(of: talk.to)), resting)
        headless.frame(at: 1.6)
        XCTAssertEqual(try XCTUnwrap(scene.glow(of: talk.to)), resting, accuracy: 0.05)
    }

    func test_R8_aToolCallSwellsItsLineLess() throws {
        let scene = Scenes.scene(world)
        let headless = try XCTUnwrap(Headless(scene: scene))
        var uses = try edge("wishlist-sync", "supabase")
        headless.frame(at: 0)
        uses.last = world.at.addingTimeInterval(5)
        var patch = WorldPatch(at: uses.last)
        patch.edges = [uses]
        scene.apply(patch)
        headless.frame(at: 0.1)
        headless.frame(at: 0.3)
        XCTAssertEqual(scene.swell(of: uses.id)?.gain, LineMetrics.toolSwellGain)
    }

    func test_R8_reduceMotionBrightensTheLineInstead() throws {
        var options = GraphOptions.board
        options.reduceMotion = true
        let scene = Scenes.scene(world, options: options)
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        headless.frame(at: 0.3)
        XCTAssertNil(scene.swell(of: try edge("halo-core", "web-perf").id))
    }
}
