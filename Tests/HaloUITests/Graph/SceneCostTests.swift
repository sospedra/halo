import AppKit
import HaloKit
import HaloUI
import XCTest

/// What the scene pays for a patch, a hidden window and a zoom: the work follows the change, not the World.
@MainActor final class SceneCostTests: XCTestCase {
    /// 300 nodes, all on the graph, in still motion, drawn until the layout has placed them.
    private func crowd() throws -> (World, GraphScene, Headless) {
        let world = Synthetic.world(sessions: 15, perSession: 19)
        var options = GraphOptions()
        options.shown.processes = .all
        let scene = Scenes.scene(world, options: options)
        let headless = try XCTUnwrap(Headless(scene: scene))
        for frame in 0..<4 { headless.frame(at: Double(frame)) }
        return (world, scene, headless)
    }

    /// A session starts a tool call, `seconds` after the World's time.
    private func toolCall(_ id: String, in world: World, at seconds: TimeInterval) throws -> WorldPatch {
        var session = try XCTUnwrap(world.nodes[NodeID(id)])
        session.state = "live.working.tool"
        session.facts.tool = ToolCall(id: ToolCallID(raw: "call-\(seconds)"), tool: "Bash", verb: .run, summary: "swift build \(seconds)")
        var patch = WorldPatch(at: world.at.addingTimeInterval(seconds))
        patch.nodes = [session]
        return patch
    }

    /// A process named vite starts under a session, `seconds` after the World's time.
    private func start(under owner: String, in world: World, at seconds: TimeInterval) throws -> WorldPatch {
        let session = try XCTUnwrap(world.nodes[NodeID(owner)])
        var process = Node(
            id: NodeID("\(owner)/vite"), kind: .process, provider: session.provider, owner: session.id,
            project: session.project, name: "vite", state: "running", since: world.at
        )
        process.facts.pid = 4_242
        var patch = WorldPatch(at: world.at.addingTimeInterval(seconds))
        patch.nodes = [process]
        patch.edges = [Edge(from: session.id, to: process.id, kind: .owns, last: patch.at)]
        return patch
    }

    /// A tool call on one session of 300 nodes draws that session again and nothing else. A process that starts
    /// draws itself and its line, and the layout hears of one change.
    func test_patchTouchesOnlyItsNodes() throws {
        let (world, scene, headless) = try crowd()
        XCTAssertEqual(world.nodes.keys.filter { scene.drawing(of: $0)?.isGone == false }.count, 300)
        let places = Dictionary(uniqueKeysWithValues: world.nodes.keys.compactMap { id in scene.position(of: id).map { (id, $0) } })
        var before = scene.work
        scene.apply(try toolCall("session/3", in: world, at: 0.2))
        headless.frame(at: 10)
        XCTAssertEqual(scene.work.drawings - before.drawings, 1, "the session of the patch draws again, alone")
        XCTAssertEqual(scene.work.lines, before.lines, "no line draws again")
        XCTAssertEqual(scene.work.layouts, before.layouts, "a caption that changes moves nothing")
        XCTAssertEqual(scene.drawing(of: NodeID("session/3"))?.captions.first?.text.hasPrefix("Running swift build"), true)

        before = scene.work
        let patch = try start(under: "session/7", in: world, at: 0.4)
        scene.apply(patch)
        headless.frame(at: 10.1)
        headless.frame(at: 10.2)
        XCTAssertEqual(scene.work.drawings - before.drawings, 1, "the new process draws, alone")
        XCTAssertEqual(scene.work.lines - before.lines, 1, "with its line")
        XCTAssertEqual(scene.work.layouts - before.layouts, 1, "and the layout hears of it once")
        XCTAssertNotNil(scene.position(of: patch.nodes[0].id))
        for (id, place) in places { XCTAssertEqual(scene.position(of: id), place, "\(id.raw) kept its place") }
    }

    /// Five patches before one frame change the World five times and the sprites once.
    func test_patchesInOneFrameApplyOnce() throws {
        let (world, scene, headless) = try crowd()
        let before = scene.work
        scene.apply(try toolCall("session/1", in: world, at: 0.1))
        scene.apply(try toolCall("session/2", in: world, at: 0.2))
        scene.apply(try start(under: "session/4", in: world, at: 0.3))
        scene.apply(try toolCall("session/5", in: world, at: 0.4))
        scene.apply(try toolCall("session/1", in: world, at: 0.5))
        XCTAssertEqual(scene.patchCount, 5)
        XCTAssertEqual(scene.world.nodes[NodeID("session/1")]?.facts.tool?.summary, "swift build 0.5", "the World holds every patch at once")
        XCTAssertEqual(scene.work.passes, before.passes, "no sprite follows before the frame")
        headless.frame(at: 10)
        XCTAssertEqual(scene.work.passes - before.passes, 1, "one pass for five patches")
        XCTAssertEqual(scene.work.drawings - before.drawings, 4, "each touched node draws once")
        XCTAssertEqual(scene.drawing(of: NodeID("session/1"))?.captions.first?.text.hasPrefix("Running swift build 0.5"), true)
        headless.frame(at: 10.1)
        XCTAssertEqual(scene.work.passes - before.passes, 1, "a frame with no patch does no pass")
    }

    /// A window that is not on screen, minimized or covered asks for no frame, whatever arrives. When it shows
    /// again, one frame brings the scene in line with every patch it missed.
    func test_hiddenWindowAsksForNoFrames() throws {
        let (world, scene, headless) = try crowd()
        let view = GraphSKView(frame: CGRect(origin: .zero, size: Scenes.board))
        view.host(scene)
        scene.apply(try toolCall("session/0", in: world, at: 0.1))
        XCTAssertFalse(view.isPaused, "a view in no window follows its scene")
        headless.frame(at: 10)

        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        window.contentView = view
        XCTAssertFalse(WindowSight.shows(window), "the window is not on screen")
        XCTAssertFalse(scene.isVisible)
        XCTAssertTrue(view.isPaused)
        let before = (frames: scene.frameCount, work: scene.work)
        scene.apply(try toolCall("session/1", in: world, at: 0.2))
        scene.apply(try start(under: "session/2", in: world, at: 0.3))
        scene.apply(try toolCall("session/3", in: world, at: 0.4))
        XCTAssertFalse(scene.gate.isOpen, "a hidden scene asks for no frame")
        XCTAssertTrue(view.isPaused)
        XCTAssertEqual(scene.frameCount, before.frames)
        XCTAssertEqual(scene.work, before.work, "and does no work for the patches")
        XCTAssertEqual(scene.world.nodes.count, world.nodes.count + 1, "the World still takes them")

        scene.isVisible = true
        XCTAssertTrue(scene.gate.isOpen)
        XCTAssertFalse(view.isPaused, "the window shows again and the view runs")
        headless.frame(at: 11)
        XCTAssertEqual(scene.work.passes - before.work.passes, 1, "one pass catches up")
        XCTAssertEqual(scene.drawing(of: NodeID("session/3"))?.captions.first?.text.hasPrefix("Running"), true)
        XCTAssertEqual(scene.drawing(of: NodeID("session/2/vite"))?.isGone, false)
        XCTAssertEqual(scene.opacity(of: NodeID("session/2/vite")), 1, "what came while hidden is there at once, with no fade")
        XCTAssertTrue(WindowSight.shows(nil))
    }

    /// A pinch from zoom 1 to 3 leaves the textures alone while it runs. Once the camera rests, the name in view
    /// draws again with the pixels the zoom needs, and a node out of view keeps the pixels of the screen.
    func test_namesRedrawSharpAfterZoom() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world, options: GraphOptions())
        let headless = try XCTUnwrap(Headless(scene: scene))
        for frame in 0..<4 { headless.frame(at: Double(frame)) }
        let near = try world.named("web-perf")
        let far = try world.named("migrations")
        let center = try XCTUnwrap(scene.position(of: near))
        scene.move(to: CameraPose(center: center, zoom: 1), animated: false)
        var time = 10.0
        headless.frame(at: time)
        XCTAssertEqual(scene.nameDensity(of: near), scene.textureScale)
        for _ in 0..<60 {
            scene.zoom(by: pow(3, 1.0 / 60), at: center)
            time += 1.0 / 120
            headless.frame(at: time)
        }
        XCTAssertEqual(scene.pose.zoom, 3, accuracy: 0.001)
        XCTAssertEqual(scene.nameDensity(of: near), scene.textureScale, "while the pinch runs, the name is the same bitmap, stretched")
        for _ in 0..<240 where (scene.nameDensity(of: near) ?? 0) < 3 * scene.textureScale {
            time += 1.0 / 60
            headless.frame(at: time)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(scene.nameDensity(of: near)), 3 * scene.textureScale, "at rest the name has a pixel per screen pixel")
        XCTAssertEqual(scene.nameDensity(of: far), scene.textureScale, "a node out of view keeps the pixels of the screen")
        XCTAssertEqual(scene.drawing(of: near)?.name?.text, "web-perf")

        scene.move(to: CameraPose(center: center, zoom: 1), animated: false)
        for _ in 0..<240 where scene.nameDensity(of: near) != scene.textureScale {
            time += 1.0 / 60
            headless.frame(at: time)
        }
        XCTAssertEqual(scene.nameDensity(of: near), scene.textureScale, "back at zoom 1 the fine textures go")
    }

    /// Scroll, pinch and pan events move the camera and do nothing else: no drawing, no line, no label,
    /// no word to the layout, no texture. That work runs once, when the camera rests.
    func test_zoomEventOnlyMovesTheCamera() throws {
        let (_, scene, headless) = try crowd()
        scene.fit(animated: false)
        var time = 10.0
        var quiet = 0
        var last = scene.work
        for _ in 0..<4_000 where quiet < 60 {
            time += 1.0 / 60
            headless.frame(at: time)
            quiet = scene.work == last ? quiet + 1 : 0
            last = scene.work
        }
        XCTAssertEqual(quiet, 60, "the scene came to rest after the fit")
        let before = (work: scene.work, pose: scene.pose, version: scene.layout.current().version)
        for step in 0..<90 {
            if step.isMultiple(of: 3) { scene.pan(by: CGVector(dx: 4, dy: -2)) } else { scene.zoom(by: 1.01, at: CGPoint(x: 30, y: 20)) }
            XCTAssertEqual(scene.work, before.work, "event \(step) did no work")
            time += 1.0 / 120
            headless.frame(at: time)
        }
        XCTAssertNotEqual(scene.pose, before.pose)
        XCTAssertGreaterThan(scene.pose.zoom, before.pose.zoom * 1.5)
        XCTAssertEqual(scene.work, before.work, "the frames of the gesture did no work either")
        XCTAssertEqual(scene.layout.current().version, before.version, "the layout heard nothing")
        for _ in 0..<30 {
            time += 1.0 / 60
            headless.frame(at: time)
        }
        XCTAssertEqual(scene.work.textPasses - before.work.textPasses, 1, "once at rest, the text takes its size, once")
        XCTAssertEqual(scene.layout.current().version, before.version, "and in still motion no node moves for a zoom")
    }
}
