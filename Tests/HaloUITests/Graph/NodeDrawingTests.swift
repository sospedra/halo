import HaloKit
import HaloUI
import XCTest

/// What each node of the busy world draws, read through the scene.
@MainActor final class NodeDrawingTests: XCTestCase {
    private var world: World!
    private var scene: GraphScene!

    override func setUp() async throws {
        world = try Scenes.world("busy")
        scene = Scenes.scene(world)
    }

    private func drawing(_ name: String) throws -> NodeDrawing {
        let node = try XCTUnwrap(world.nodes.values.first { $0.name == name }, name)
        return try XCTUnwrap(scene.drawing(of: node.id), name)
    }

    private func captions(_ name: String) throws -> [String] {
        try drawing(name).captions.map(\.text)
    }

    func test_R1_everyKindDrawsItsShape() throws {
        XCTAssertEqual(try drawing("web-perf").shape, .session)
        XCTAssertEqual(try drawing("pr-watch").shape, .sleeping)
        XCTAssertEqual(try drawing("blog-draft").shape, .dormant)
        XCTAssertEqual(try drawing("bundle-scan").shape, .subagent)
        XCTAssertEqual(try drawing("swift build").shape, .process)
        XCTAssertEqual(try drawing("next dev").shape, .listening)
        XCTAssertEqual(try drawing("linear").shape, .hexagon)
        XCTAssertEqual(try drawing("tech-spec.md").shape, .paper)
        XCTAssertEqual(world.nodes.keys.filter { scene.drawing(of: $0) == nil }, [])
    }

    func test_R1_everyNodeHasAHitAreaOf28Points() throws {
        for id in world.nodes.keys {
            let drawing = try XCTUnwrap(scene.drawing(of: id))
            XCTAssertGreaterThanOrEqual(drawing.hitRadius * 2, 28)
        }
    }

    func test_R1_aPatchAddsAndRemovesANode() throws {
        let owner = try XCTUnwrap(world.nodes.values.first { $0.name == "halo-core" })
        var helper = Node(
            id: NodeID("claude-code/subagent/helper"), kind: .subagent, provider: owner.provider, owner: owner.id,
            project: owner.project, name: "helper", state: "live.working.thinking", since: world.at
        )
        helper.facts.tokens = TokenCount(input: 40_000, output: 4_000)
        var added = WorldPatch(at: world.at.addingTimeInterval(1))
        added.nodes = [helper]
        added.edges = [Edge(from: owner.id, to: helper.id, kind: .owns, last: added.at)]
        scene.apply(added)
        XCTAssertEqual(scene.drawing(of: helper.id)?.shape, .subagent)
        XCTAssertNotNil(scene.line(of: EdgeID(from: owner.id, to: helper.id, kind: .owns)))
        var removed = WorldPatch(at: world.at.addingTimeInterval(2))
        removed.removedNodes = [helper.id]
        removed.removedEdges = [EdgeID(from: owner.id, to: helper.id, kind: .owns)]
        scene.apply(removed)
        XCTAssertNil(scene.drawing(of: helper.id))
        XCTAssertEqual(scene.patchCount, 2)
    }

    func test_R2_theDotTellsTheState() throws {
        XCTAssertEqual(try drawing("web-perf").dot, .working)
        XCTAssertEqual(try drawing("halo-core").dot, .working)
        XCTAssertEqual(try drawing("auth-statechart").dot, .needsYou)
        XCTAssertEqual(try drawing("migrations").dot, .idle)
        XCTAssertEqual(try drawing("pr-watch").dot, .idle)
        XCTAssertNil(try drawing("blog-draft").dot)
    }

    func test_R2_glowAndOpacityFollowTheState() throws {
        XCTAssertEqual(try drawing("web-perf").glow, 0.6)
        XCTAssertEqual(try drawing("auth-statechart").glow, 0.32)
        XCTAssertEqual(try drawing("migrations").glow, 0.16)
        XCTAssertEqual(try drawing("migrations").bodyOpacity, 0.62)
        XCTAssertEqual(try drawing("web-perf").bodyOpacity, 1)
        XCTAssertTrue(try drawing("web-perf").animates)
        XCTAssertTrue(try drawing("auth-statechart").animates)
        XCTAssertFalse(try drawing("migrations").animates)
    }

    func test_R2_theErrorFlagTurnsTheDotRed() throws {
        var node = try XCTUnwrap(world.nodes.values.first { $0.name == "web-perf" })
        node.flags = [.error]
        var patch = WorldPatch(at: world.at)
        patch.nodes = [node]
        scene.apply(patch)
        XCTAssertEqual(scene.drawing(of: node.id)?.dot, .error)
        XCTAssertEqual(scene.drawing(of: node.id)?.glow, 0.3)
        XCTAssertEqual(scene.drawing(of: node.id)?.captions.first?.text, "Error · 4m")
    }

    func test_R2_sizeIsTokensAndTheRingIsContext() throws {
        let webPerf = try drawing("web-perf")
        XCTAssertEqual(webPerf.radius, 12 + 18 * 1.8.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(webPerf.context, 0.62)
        XCTAssertLessThan(try drawing("migrations").radius, webPerf.radius)
    }

    func test_R2_sleepingSessionCountsDownItsWait() throws {
        let wait = try XCTUnwrap(try drawing("pr-watch").wait)
        XCTAssertEqual(wait, 252.0 / 600.0, accuracy: 1e-9)
    }

    /// Decision 9.19: a cost the provider estimated draws with ≈ until the status line reports the real one.
    func test_R15_estimatedCostDrawsApproximately() throws {
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == "web-perf" }?.id)
        world.nodes[id]?.facts.costIsEstimate = true
        scene = Scenes.scene(world)
        XCTAssertEqual(try captions("web-perf").last, "3/7 · +128 \u{2212}40 · ≈$1.84")
    }

    func test_R15_captionsShowStateTimeTasksLinesAndCost() throws {
        XCTAssertEqual(try captions("web-perf"), ["Thinking · 4m", "3/7 · +128 \u{2212}40 · $1.84"])
        XCTAssertEqual(try captions("auth-statechart"), ["Needs you · 2m", "$0.61"])
        XCTAssertEqual(try captions("inbox-digest"), ["Idle · 4m", "Done · +12 \u{2212}3 · $0.22"])
        XCTAssertEqual(try captions("halo-core").first, "Running swift build · 40s")
        XCTAssertEqual(try captions("spritekit"), ["Thinking · 30s", "+36 \u{2212}4 · $0.38"])
        XCTAssertEqual(try drawing("auth-statechart").captions.first?.runs.first?.tone, Tokens.State.needsYou)
    }

    func test_R15_loopingSessionShowsItsNextRun() throws {
        XCTAssertEqual(try captions("pr-watch"), ["Next run in 4:12", "Every 10m · $0.04"])
    }

    func test_R15_failedProcessShowsItsReasonAndBadge() throws {
        let vitest = try drawing("vitest")
        XCTAssertTrue(vitest.badge)
        XCTAssertEqual(vitest.captions.first?.text, "vitest · exit 1")
        XCTAssertEqual(vitest.captions.first?.runs.last?.tone, Tokens.State.error)
        XCTAssertFalse(try drawing("swift build").badge)
    }

    func test_R15_serverShowsItsPortAndHealth() throws {
        let server = try drawing("next dev")
        XCTAssertEqual(server.inside, "3000")
        XCTAssertTrue(server.portOpen)
        XCTAssertEqual(try drawing("supabase").inside, "21")
    }

    func test_R15_projectLabelCarriesTheSharedBranch() throws {
        let lantern = scene.projectLabel(ProjectID("/Users/dev/code/lantern")).map(\.text)
        XCTAssertEqual(lantern, ["LANTERN", "feat/lcp-budget · PR #812"])
        XCTAssertEqual(scene.projectLabel(ProjectID("/Users/dev/code/lantern")).last?.symbol, .check)
        XCTAssertEqual(scene.projectLabel(ProjectID("/Users/dev/code/sospedra.me")).map(\.text), ["SOSPEDRA.ME"])
        scene.move(to: CameraPose(center: .zero, zoom: 2), animated: false)
        XCTAssertEqual(try captions("web-perf").count, 2, "the label shows the branch, so line 3 is left out")
    }

    func test_R15_branchLineShowsWhenTheProjectHasNoSharedBranch() throws {
        var node = try XCTUnwrap(world.nodes.values.first { $0.name == "inbox-digest" })
        node.facts.branch = "fix/other"
        var patch = WorldPatch(at: world.at)
        patch.nodes = [node]
        scene.apply(patch)
        scene.move(to: CameraPose(center: .zero, zoom: 1.3), animated: false)
        XCTAssertEqual(try captions("web-perf").last, "feat/lcp-budget · PR #812")
        XCTAssertEqual(try drawing("web-perf").captions.last?.symbol, .check)
    }

    func test_R15_captionsFollowZoomAndTheSecondLineSetting() throws {
        scene.move(to: CameraPose(center: .zero, zoom: 0.5), animated: false)
        XCTAssertEqual(try captions("web-perf"), [])
        scene.move(to: CameraPose(center: .zero, zoom: 1), animated: false)
        var options = GraphOptions.board
        options.secondLine = .never
        scene.options = options
        XCTAssertEqual(try captions("web-perf"), ["Thinking · 4m"])
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == "web-perf" }).id
        scene.focused = id
        XCTAssertEqual(try captions("web-perf").count, 2, "line 2 always shows for the focused node")
    }

    func test_R14_reduceMotionStopsEveryContinuousMotion() throws {
        var options = GraphOptions.board
        options.reduceMotion = true
        scene.options = options
        for id in world.nodes.keys {
            XCTAssertFalse(try XCTUnwrap(scene.drawing(of: id)).animates)
        }
    }
}
