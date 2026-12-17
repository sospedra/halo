import AppKit
import HaloKit
import HaloUI
import SpriteKit
import XCTest

/// A1, A8, A10 and A11: state without color, straight names, hit areas and the second caption line.
@MainActor final class GraphReadingTests: XCTestCase {
    static let at = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// One session in a state, alone in its World, so its picture shows nothing else.
    static func session(_ state: StatePath, flags: Set<Flag> = []) -> World {
        var node = Node(
            id: NodeID("claude-code/session/one"), kind: .session, provider: ProviderID("claude-code"),
            project: ProjectID("/Users/dev/code/lantern"), name: "web-perf", state: state, since: at.addingTimeInterval(-120), flags: flags
        )
        node.facts.tokens = TokenCount(input: 900_000, output: 100_000)
        node.facts.context = 0.5
        if state == "live.sleeping" { node.facts.wake = Wake(at: at.addingTimeInterval(300), every: 600) }
        var world = World(at: at)
        world.nodes[node.id] = node
        world.colors[node.id] = .sierra
        return world
    }

    /// The node's square in a 2x picture, in gray.
    private func grayscale(_ world: World, _ options: GraphOptions) throws -> (symbol: StateSymbol?, gray: [Double]) {
        let scene = Scenes.scene(world, options: options)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene, scale: 2))
        headless.frame(at: 0)
        headless.frame(at: AuditScreens.settled)
        let id = try XCTUnwrap(world.nodes.keys.first)
        let drawing = try XCTUnwrap(scene.drawing(of: id))
        let center = scene.viewPoint(of: try XCTUnwrap(scene.position(of: id)))
        let side = Int((drawing.radius + 8) * 2)
        let pixels = try XCTUnwrap(Pixels(try XCTUnwrap(headless.image())))
        let top = Int(Scenes.board.height - center.y) * 2 - side
        let left = Int(center.x) * 2 - side
        let gray = Pixels.points(in: CGRect(x: left, y: top, width: 2 * side, height: 2 * side)).map { point in
            pixels.tone(at: point).map(Contrast.luminance) ?? 0
        }
        return (drawing.symbol, gray)
    }

    /// With Differentiate Without Color on and the symbols setting off, a gray picture still tells all six states apart.
    func test_A1_grayscaleScreenshotTellsAllSixStatesApart() throws {
        var options = GraphOptions.board
        options.stateSymbols = false
        options.differentiateWithoutColor = true
        let states: [(String, World)] = [
            ("working", Self.session("live.working.thinking")), ("needs you", Self.session("live.blocked")),
            ("idle", Self.session("live.idle")), ("sleeping", Self.session("live.sleeping")),
            ("error", Self.session("live.idle", flags: [.error])), ("dormant", Self.session("dormant")),
        ]
        let shots = try states.map { name, world in (name, try grayscale(world, options)) }
        XCTAssertEqual(shots.map(\.1.symbol), [nil, .hand, nil, .clock, .exclamation, nil])
        for (index, first) in shots.enumerated() {
            for second in shots.dropFirst(index + 1) {
                let difference = zip(first.1.gray, second.1.gray).map { abs($0 - $1) }.reduce(0, +) / Double(first.1.gray.count)
                XCTAssertGreaterThan(difference, 0.002, "\(first.0) and \(second.0) look the same in gray")
            }
        }
        options.differentiateWithoutColor = false
        XCTAssertNil(try grayscale(Self.session("live.blocked"), options).symbol, "symbols follow the setting")
        var world = try Scenes.world("busy")
        let linear = try world.named("linear")
        world.nodes[linear]?.state = "failing"
        let busy = Scenes.scene(world)
        XCTAssertEqual(busy.drawing(of: try world.named("next dev"))?.inside, "3000", "a listening process shows its port")
        XCTAssertEqual(busy.drawing(of: linear)?.badge, true, "a failing connection shows the error badge")
        options.stateSymbols = false
        XCTAssertEqual(Scenes.scene(world, options: options).drawing(of: linear)?.badge, false)
    }

    // MARK: - A8

    /// Straight names sit under the node, centered. VoiceOver always reads the plain name.
    func test_A8_straightNamesSitUnderTheNode() throws {
        var world = try Scenes.world("busy")
        let curved = try AuditScreens.stage("busy")
        world.settings = [AppearanceSettings.names: .text("straight")]
        let scene = Scenes.scene(world)
        XCTAssertFalse(scene.options.curvedNames)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: AuditScreens.settled)
        let id = try world.named("web-perf")
        XCTAssertNil(scene.drawing(of: id)?.nameRadius)
        XCTAssertNotNil(curved.scene.drawing(of: id)?.nameRadius)
        let name = try XCTUnwrap(scene.texts().first { $0.text == "web-perf" })
        let center = scene.viewPoint(of: try XCTUnwrap(scene.position(of: id)))
        let radius = try XCTUnwrap(scene.drawing(of: id)).radius * Double(scene.pose.zoom)
        XCTAssertEqual(name.frame.midX, center.x, accuracy: 1)
        XCTAssertGreaterThan(name.frame.minY, Scenes.board.height - center.y + radius)
        XCTAssertTrue(NodeSpeech.make(try XCTUnwrap(world.nodes[id]), in: world, looks: ChartLooks()).label.hasPrefix("web-perf, "))
        try Checkout.writePNG(try XCTUnwrap(headless.snapshot()), to: Checkout.build.appending(path: "a8-straight-names.png"))
    }

    // MARK: - A10

    /// A click 14 pt from the center of a 7 pt subagent selects it, at zoom 1 and zoomed out to 0.5.
    /// The click lands half a point inside the edge of the 28 pt area, clear of rounding.
    /// A hover shows its name.
    func test_A10_aClick14PointsFromATinySubagentHitsIt() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        headless.frame(at: AuditScreens.settled)
        let tiny = try world.named("bundle-scan")
        XCTAssertEqual(scene.drawing(of: tiny)?.radius, 7)
        let view = GraphSKView(frame: CGRect(origin: .zero, size: Scenes.board))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.host(scene)
        var selected: [NodeID?] = []
        scene.onSelect = { selected.append($0) }
        for zoom in [1.0, 0.5] {
            scene.move(to: CameraPose(center: try XCTUnwrap(scene.position(of: tiny)), zoom: zoom), animated: false)
            click(view, at: try away(from: tiny, in: scene, by: Metrics.hitArea / 2 - 0.5))
        }
        XCTAssertEqual(selected, [tiny, tiny])
        XCTAssertFalse(scene.drawing(of: tiny)?.captions.contains { $0.text == "bundle-scan" } ?? true)
        view.mouseMoved(with: try event(.mouseMoved, view, at: scene.viewPoint(of: try XCTUnwrap(scene.position(of: tiny)))))
        XCTAssertTrue(scene.drawing(of: tiny)?.captions.contains { $0.text == "bundle-scan" } ?? false, "a hover shows its name")
    }

    /// A point in the view, 14 screen points from a node, on the side farthest from every other node.
    private func away(from id: NodeID, in scene: GraphScene, by points: CGFloat) throws -> CGPoint {
        let center = scene.viewPoint(of: try XCTUnwrap(scene.position(of: id)))
        let others = scene.world.nodes.keys.filter { $0 != id }.compactMap { scene.position(of: $0).map(scene.viewPoint) }
        let candidates = stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 8).map { angle in
            CGPoint(x: center.x + points * cos(angle), y: center.y + points * sin(angle))
        }
        let clearance: (CGPoint) -> CGFloat = { point in others.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? .infinity }
        return try XCTUnwrap(candidates.max { clearance($0) < clearance($1) })
    }

    private func click(_ view: GraphSKView, at point: CGPoint) {
        guard let down = try? event(.leftMouseDown, view, at: point), let up = try? event(.leftMouseUp, view, at: point) else { return }
        view.mouseDown(with: down)
        view.mouseUp(with: up)
    }

    private func event(_ type: NSEvent.EventType, _ view: GraphSKView, at point: CGPoint) throws -> NSEvent {
        let location = view.convert(point, to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    // MARK: - A11

    /// Caption line 2 shows always, on hover and focus, or never. The focused node always shows it.
    func test_A11_secondCaptionLineFollowsItsSetting() throws {
        let world = try Scenes.world("busy")
        let id = try world.named("web-perf")
        let line2 = "3/7 · +128 −40 · $1.84"
        let expected: [(String, GraphOptions.SecondLine, Bool)] = [("always", .always, true), ("hover", .hover, false), ("never", .never, false)]
        for (value, setting, shows) in expected {
            var configured = world
            configured.settings = [AppearanceSettings.details: .text(value)]
            let scene = Scenes.scene(configured)
            XCTAssertEqual(scene.options.secondLine, setting)
            XCTAssertEqual(scene.drawing(of: id)?.captions.contains { $0.text == line2 }, shows, value)
            scene.focused = id
            XCTAssertEqual(scene.drawing(of: id)?.captions.contains { $0.text == line2 }, true, "\(value): the focused node shows it")
            scene.focused = nil
            scene.layout.settle()
            let headless = try XCTUnwrap(Headless(scene: scene))
            headless.frame(at: 0)
            scene.fit(animated: false)
            headless.frame(at: AuditScreens.settled)
            try Checkout.writePNG(try XCTUnwrap(headless.snapshot()), to: Checkout.build.appending(path: "a11-second-line-\(value).png"))
        }
    }
}
