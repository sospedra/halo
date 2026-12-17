import AppKit
import HaloKit
import HaloUI
import XCTest

/// The graph as it opens by default: still, with few things on it. A node takes a free place once and keeps it.
@MainActor final class StillGraphTests: XCTestCase {
    /// A scene with the options a new person has, drawn until the layout has placed every node.
    private func placed(_ world: World, options: GraphOptions = GraphOptions()) throws -> (GraphScene, Headless) {
        let scene = Scenes.scene(world, options: options)
        let headless = try XCTUnwrap(Headless(scene: scene))
        for frame in 0..<4 { headless.frame(at: Double(frame)) }
        return (scene, headless)
    }

    private func positions(_ scene: GraphScene) -> [NodeID: CGPoint] {
        var found: [NodeID: CGPoint] = [:]
        for id in scene.world.nodes.keys where scene.drawing(of: id)?.isGone == false { found[id] = scene.position(of: id) }
        return found
    }

    /// The busy world and the crowded world in still motion: no shape and no text of one node meets another's.
    func test_stillGraphHasNoOverlappingMarks() throws {
        for (name, world) in [("busy", try Scenes.world("busy")), ("crowded", try Scenes.world(file: "3e/crowded.json"))] {
            var options = GraphOptions()
            options.shown.processes = .all
            options.shown.dormantFor = nil
            let (scene, headless) = try placed(world, options: options)
            for step in 0..<3 {
                scene.fit(animated: false)
                headless.frame(at: 10 + Double(step))
                headless.frame(at: 10.5 + Double(step))
            }
            print("STILL \(name) zoom=\(scene.pose.zoom) nodes=\(positions(scene).count)")
            XCTAssertEqual(LayoutTests.overlaps(scene.marks(), world), [], name)
            XCTAssertTrue(scene.layout.current().asleep, name)
            try Checkout.writePNG(try XCTUnwrap(headless.snapshot()), to: Checkout.build.appending(path: "still-\(name).png"))
        }
    }

    private func session(_ name: String, in project: String, world: World) -> Node {
        var node = Node(
            id: NodeID("claude-code/session/\(name)"), kind: .session, provider: ProviderID("claude-code"),
            project: ProjectID(project), name: name, state: "live.working.thinking", since: world.at
        )
        node.facts.tokens = TokenCount(input: 300_000, output: 40_000)
        return node
    }

    /// A subagent at work, or a server that listens, under an owner, with its line.
    private func owned(_ name: String, _ kind: NodeKind, by owner: Node) -> (Node, Edge) {
        var node = Node(
            id: NodeID("\(owner.id.raw)/\(name)"), kind: kind, provider: owner.provider, owner: owner.id,
            project: owner.project, name: name, state: kind == .process ? "listening" : "live.working.thinking", since: owner.since
        )
        if kind == .process { node.facts.ports = [5_173] }
        return (node, Edge(from: owner.id, to: node.id, kind: .owns, last: owner.since))
    }

    /// In still motion, new things take free places and every other node keeps its own: a subagent and a server
    /// under a session, a session in a project on the graph, a session of a new project. A node that leaves
    /// moves nothing either.
    func test_newNodeMovesNoOtherNode() throws {
        let world = try Scenes.world("busy")
        var options = GraphOptions()
        options.shown.processes = .all
        let (scene, headless) = try placed(world, options: options)
        XCTAssertEqual(scene.options.motion, .still)
        let before = positions(scene)
        XCTAssertGreaterThan(before.count, 20)

        let owner = try XCTUnwrap(world.nodes[try world.named("halo-core")])
        let helper = owned("helper", .subagent, by: owner)
        let server = owned("vite", .process, by: owner)
        let peer = session("release-notes", in: owner.project.raw, world: world)
        let stranger = session("tax-letters", in: "/Users/dev/code/ledger", world: world)
        var patch = WorldPatch(at: world.at.addingTimeInterval(0.5))
        patch.nodes = [helper.0, server.0, peer, stranger]
        patch.edges = [helper.1, server.1]
        scene.apply(patch)
        for frame in 0..<4 { headless.frame(at: 10 + Double(frame) * 0.5) }

        let after = positions(scene)
        for (id, place) in before { XCTAssertEqual(after[id], place, "\(world.nodes[id]?.name ?? id.raw) moved") }
        for node in patch.nodes { XCTAssertNotNil(after[node.id], "\(node.name) has a place") }
        XCTAssertEqual(LayoutTests.overlaps(scene.marks(), scene.world), [], "the new nodes took free places")
        let home = try XCTUnwrap(after[owner.id])
        let near = try XCTUnwrap(after[helper.0.id])
        XCTAssertLessThan(hypot(near.x - home.x, near.y - home.y), 160, "a new thing sits by its owner")
        XCTAssertTrue(scene.layout.current().asleep, "the layout placed them and sleeps")

        var gone = WorldPatch(at: world.at.addingTimeInterval(1))
        gone.removedNodes = [peer.id, server.0.id]
        gone.removedEdges = [server.1.id]
        scene.apply(gone)
        for frame in 0..<4 { headless.frame(at: 20 + Double(frame) * 0.5) }
        let left = positions(scene)
        for (id, place) in after where left[id] != nil { XCTAssertEqual(left[id], place, "\(scene.world.nodes[id]?.name ?? id.raw) moved") }
        XCTAssertNil(scene.drawing(of: peer.id))
    }

    /// In still motion a caption that outgrows the room of its node is cut, with its time kept, so it never
    /// reaches a neighbour. The node with the focus shows all of it.
    func test_aLongCaptionIsCutToItsRoom() throws {
        var world = try Scenes.world("busy")
        let id = try world.named("halo-core")
        world.nodes[id]?.facts.tool?.summary = "Sources/HaloUI/Graph/Layout/StillPlacer.swift"
        let (scene, headless) = try placed(world)
        scene.move(to: CameraPose(center: try XCTUnwrap(scene.position(of: id)), zoom: 0.7), animated: false)
        headless.frame(at: 10)
        let cut = try XCTUnwrap(scene.drawing(of: id)?.captions.first?.text)
        XCTAssertTrue(cut.contains("…") && cut.hasSuffix(" · 40s"), cut)
        XCTAssertTrue(cut.hasPrefix("Running …") && cut.contains(".swift"), "the tool and the end of the path stay: \(cut)")
        XCTAssertLessThan(cut.count, "Running …ph/Layout/StillPlacer.swift · 40s".count)
        XCTAssertEqual(LayoutTests.overlaps(scene.marks(), world), [])
        scene.focused = id
        XCTAssertEqual(scene.drawing(of: id)?.captions.first?.text, "Running …ph/Layout/StillPlacer.swift · 40s", "the focus shows the whole line")
    }

    /// A drag puts a node where the person drops it. It stays there when other nodes come, and nothing else
    /// moves for the drag. A fit then counts the node where it is.
    func test_aDraggedNodeStaysWhereItIsDropped() throws {
        let world = try Scenes.world("busy")
        let (scene, headless) = try placed(world)
        let dragged = try world.named("migrations")
        let before = positions(scene)
        let drop = CGPoint(x: 900, y: -500)
        scene.layout.pin(dragged, at: drop, dragging: true)
        scene.layout.pin(dragged, at: drop, dragging: false)
        headless.frame(at: 10)
        XCTAssertEqual(scene.position(of: dragged), drop)
        XCTAssertTrue(scene.layout.current().asleep)
        for (id, place) in before where id != dragged { XCTAssertEqual(scene.position(of: id), place, "\(world.nodes[id]?.name ?? id.raw) moved") }

        let owner = try XCTUnwrap(world.nodes[dragged])
        let server = owned("vite", .process, by: owner)
        var patch = WorldPatch(at: world.at.addingTimeInterval(0.5))
        patch.nodes = [server.0]
        patch.edges = [server.1]
        scene.apply(patch)
        headless.frame(at: 11)
        headless.frame(at: 12)
        XCTAssertEqual(scene.position(of: dragged), drop, "the dropped node stays")
        let near = try XCTUnwrap(scene.position(of: server.0.id))
        XCTAssertLessThan(hypot(near.x - drop.x, near.y - drop.y), 160, "what it owns next sits by it, where it is now")
        XCTAssertTrue(try XCTUnwrap(scene.contentBounds()).contains(drop))
    }

    /// Still motion: the layout sleeps as soon as it placed what is new, also while sessions work.
    /// Lively motion: the forces come to rest and the layout sleeps, and a caption that changes does not wake the forces.
    func test_layoutSleepsWhenSettled() throws {
        let world = try Scenes.world("busy")
        let (still, headless) = try placed(world)
        XCTAssertTrue(world.nodes.values.contains { $0.state == "live.working.thinking" }, "sessions are at work")
        XCTAssertTrue(still.layout.current().asleep, "a still graph that placed its nodes sleeps")
        XCTAssertFalse(still.layout.current().cooling)
        let moved = still.layout.current().version
        still.layout.advance(ticks: 240)
        XCTAssertEqual(still.layout.current().version, moved, "two seconds on, the layout ran no tick")
        var renamed = try XCTUnwrap(world.nodes[try world.named("web-perf")])
        renamed.name = "web-perf-with-a-much-longer-name"
        var patch = WorldPatch(at: world.at.addingTimeInterval(0.5))
        patch.nodes = [renamed]
        still.apply(patch)
        headless.frame(at: 10)
        XCTAssertTrue(still.layout.current().asleep, "a name that grows wakes nothing")

        var options = GraphOptions.board
        options.reduceMotion = true
        let lively = Scenes.scene(world, options: options)
        let frames = try XCTUnwrap(Headless(scene: lively))
        XCTAssertFalse(lively.layout.current().asleep, "a lively graph starts warm")
        lively.layout.settle()
        frames.frame(at: 0)
        XCTAssertTrue(lively.layout.current().asleep, "the forces came to rest")
        lively.apply(patch)
        frames.frame(at: 1)
        XCTAssertFalse(lively.layout.current().cooling, "a caption that changes does not warm the forces")
        lively.layout.advance(ticks: 240)
        XCTAssertTrue(lively.layout.current().asleep, "the footprints parted and the layout sleeps again")
        frames.frame(at: 2)
        XCTAssertEqual(LayoutTests.overlaps(lively.marks(), lively.world).filter { $0.contains("web-perf") }, [])

        let turning = Scenes.scene(world)
        turning.layout.settle()
        XCTAssertFalse(turning.layout.current().asleep, "in lively motion, owned things orbit a working owner")
        turning.isVisible = false
        XCTAssertTrue(turning.layout.current().asleep, "with no window to show it, the lively layout rests too")
        turning.isVisible = true
        XCTAssertFalse(turning.layout.current().asleep)
    }

    /// A new person's graph: live sessions and what listens. Old sessions, what they own, and processes that
    /// only run stay off it. Names sit straight under their nodes.
    func test_defaultsKeepTheGraphSmall() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world, options: GraphOptions())
        let shown = Set(world.nodes.values.filter { scene.drawing(of: $0.id)?.isGone == false }.map(\.name))
        for name in ["blog-draft", "swift build", "vitest", "pnpm test"] { XCTAssertFalse(shown.contains(name), "\(name) stays off the graph") }
        for name in ["web-perf", "pr-watch", "next dev", "expo", "linear", "tech-spec.md", "bundle-scan"] { XCTAssertTrue(shown.contains(name), name) }
        XCTAssertEqual(scene.projectLabel(ProjectID("/Users/dev/code/sospedra.me")), [], "a project with no live session has no label")
        let webPerf = try XCTUnwrap(scene.drawing(of: try world.named("web-perf")))
        XCTAssertNil(webPerf.nameRadius, "names are straight")
        XCTAssertEqual(webPerf.name?.text, "web-perf")

        var asleep = world
        let owner = try world.named("halo-core")
        asleep.nodes[owner]?.state = "dormant"
        let quiet = Scenes.scene(asleep, options: GraphOptions())
        for name in ["halo-core", "tech-spec.md", "doc-writer"] {
            XCTAssertEqual(quiet.drawing(of: try world.named(name))?.isGone, true, "\(name) leaves with its old session")
        }

        XCTAssertEqual(SettingsTable.row(GraphSettings.processes)?.fallback, .text("listening"))
        XCTAssertEqual(SettingsTable.row(GraphSettings.dormantFor)?.fallback, .text("never"))
        XCTAssertEqual(SettingsTable.row(AppearanceSettings.names)?.fallback, .text("straight"))
        var kept = world
        kept.settings = [GraphSettings.dormantFor: .text("24h"), GraphSettings.processes: .text("all"), AppearanceSettings.names: .text("curved")]
        let full = Scenes.scene(kept, options: GraphOptions())
        XCTAssertEqual(full.drawing(of: try world.named("blog-draft"))?.isGone, false, "the settings bring them back")
        XCTAssertEqual(full.drawing(of: try world.named("swift build"))?.isGone, false)
        XCTAssertNotNil(full.drawing(of: try world.named("web-perf"))?.nameRadius)
    }

    /// A session a person hid leaves the graph with what it owns, and returns when the person unhides it.
    func test_hiddenSessionLeavesTheGraph() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world, options: GraphOptions())
        let session = try world.named("halo-core")
        let owned = try world.named("tech-spec.md")
        let other = try world.named("web-perf")
        XCTAssertEqual(scene.drawing(of: session)?.isGone, false)
        XCTAssertEqual(scene.drawing(of: owned)?.isGone, false)

        var hide = WorldPatch(at: world.at)
        hide.hidden = [.node(session): "quiet"]
        scene.apply(hide)
        XCTAssertNotEqual(scene.drawing(of: session)?.isGone, false, "a hidden session is off the graph")
        XCTAssertNotEqual(scene.drawing(of: owned)?.isGone, false, "what it owns leaves with it")
        XCTAssertEqual(scene.drawing(of: other)?.isGone, false, "every other session stays")

        var unhide = WorldPatch(at: world.at)
        unhide.hidden = [:]
        scene.apply(unhide)
        XCTAssertEqual(scene.drawing(of: session)?.isGone, false, "Unhide shows it again")
        XCTAssertEqual(scene.drawing(of: owned)?.isGone, false)
    }

    /// Tasks, lines and cost show under a name with the pointer on the node or the focus, and not otherwise.
    /// The Details setting shows them always.
    func test_detailsShowOnHoverByDefault() throws {
        let world = try Scenes.world("busy")
        let id = try world.named("web-perf")
        let details = "3/7 · +128 \u{2212}40 · $1.84"
        let (scene, _) = try placed(world)
        XCTAssertEqual(scene.drawing(of: id)?.captions.map(\.text), ["Thinking · 4m"])
        XCTAssertEqual(SettingsTable.row(AppearanceSettings.details)?.fallback, .text("hover"))

        let view = GraphSKView(frame: CGRect(origin: .zero, size: Scenes.board))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.host(scene)
        let point = view.convert(scene.viewPoint(of: try XCTUnwrap(scene.position(of: id))), to: nil)
        let hover = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ))
        let places = positions(scene)
        view.mouseMoved(with: hover)
        XCTAssertEqual(scene.drawing(of: id)?.captions.map(\.text).contains(details), true, "the pointer shows the details")
        scene.catchUp()
        XCTAssertEqual(positions(scene), places, "and no node moves for it")
        let away = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: CGPoint(x: 2, y: 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ))
        view.mouseMoved(with: away)
        XCTAssertEqual(scene.drawing(of: id)?.captions.map(\.text), ["Thinking · 4m"])
        scene.focused = id
        XCTAssertEqual(scene.drawing(of: id)?.captions.map(\.text).contains(details), true, "the selected node shows them")

        var always = world
        always.settings = [AppearanceSettings.details: .text("always")]
        XCTAssertEqual(Scenes.scene(always, options: GraphOptions()).drawing(of: id)?.captions.map(\.text).contains(details), true)
    }
}
