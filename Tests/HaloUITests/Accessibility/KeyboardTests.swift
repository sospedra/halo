import AppKit
import HaloKit
import HaloUI
import XCTest

/// A2: the whole graph works from the keyboard, and focus shows as a 2 pt accent ring at R + 6.
@MainActor final class KeyboardTests: XCTestCase {
    /// The window's keys as AppKit delivers them: each key event becomes a chord, and the KeyMap router runs it,
    /// as the window's key monitor does. The focus map holds the scene's layout, as the shell builds it.
    @MainActor private struct Walk {
        let model: ShellModel
        let scene: GraphScene
        let headless: Headless
        let router: KeyRouter

        @discardableResult
        func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> KeyOutcome {
            let points = Dictionary(uniqueKeysWithValues: model.world.nodes.keys.compactMap { id in scene.position(of: id).map { (id, $0) } })
            model.update(FocusMap.make(model.world, looks: model.looks, points: points))
            guard let event = Self.event(characters, code: code, flags), let chord = KeyChord(event: event) else { return .unused }
            let outcome = router.press(chord)
            scene.focused = model.ui.focusedNode
            return outcome
        }

        static func event(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )
        }
    }

    /// Key codes of the keys the walks press.
    private enum Code {
        static let j: UInt16 = 38, enter: UInt16 = 36, tab: UInt16 = 48
        static let arrows: [(String, UInt16)] = [("←", 123), ("→", 124), ("↓", 125), ("↑", 126)]
    }

    private func walk(_ world: World, board: AskBoard) throws -> Walk {
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        let model = ShellModel(looks: TestLooks())
        model.show(world)
        let inspector = InspectorController(hub: FixedHub(fixed: world), world: world)
        return Walk(model: model, scene: scene, headless: headless, router: KeyRouter(model: model, inspector: inspector, board: board))
    }

    /// ⌘J reaches the oldest request, ⌘J again the next, then ⌘↩ answers it. No pointer event takes part:
    /// every key is a key event that the KeyMap router runs, as the window's key monitor runs it.
    func test_A2_keyboardWalkAnswersAPermission() throws {
        let world = try Scenes.world("needs-you")
        let board = AskBoard(looks: TestLooks(), world: world)
        var sent: [Intent] = []
        board.send = { sent.append($0) }
        let walk = try walk(world, board: board)
        walk.press("j", code: Code.j, .command)
        XCTAssertEqual(walk.scene.focused, NeedsYou.auth)
        walk.press("j", code: Code.j, .command)
        XCTAssertEqual(walk.scene.focused, NeedsYou.perf)
        let ring = try XCTUnwrap(walk.scene.drawing(of: NeedsYou.perf)?.focusRing)
        XCTAssertEqual(ring, try XCTUnwrap(walk.scene.drawing(of: NeedsYou.perf)).radius + 6, accuracy: 1e-9)

        XCTAssertEqual(walk.press("\r", code: Code.enter, .command), .done)
        XCTAssertEqual(sent, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
        var core = Core(world)
        let effects = core.send(try XCTUnwrap(sent.first))
        XCTAssertEqual(effects.commands, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
        board.apply(try XCTUnwrap(effects.patch))
        XCTAssertNil(board.request(of: NeedsYou.perf), "the request is answered")
    }

    /// ⇥ follows priority: needs you, errors, working, then the rest. Arrows take the nearest node that way.
    func test_A2_tabFollowsPriorityAndArrowsMoveByDirection() throws {
        let world = try Scenes.world("busy")
        let walk = try walk(world, board: AskBoard(looks: TestLooks(), world: world))
        walk.press("\t", code: Code.tab)
        XCTAssertEqual(world.nodes[try XCTUnwrap(walk.scene.focused)]?.name, "auth-statechart", "Tab starts at what needs you")
        walk.press("\t", code: Code.tab)
        XCTAssertEqual(world.nodes[try XCTUnwrap(walk.scene.focused)]?.name, "vitest", "then errors")
        for (arrow, code) in Code.arrows {
            let before = try XCTUnwrap(walk.scene.focused)
            walk.press(arrow, code: code)
            let after = try XCTUnwrap(walk.scene.focused)
            let (from, to) = (try XCTUnwrap(walk.scene.position(of: before)), try XCTUnwrap(walk.scene.position(of: after)))
            switch arrow {
            case "←": XCTAssertLessThanOrEqual(to.x, from.x)
            case "→": XCTAssertGreaterThanOrEqual(to.x, from.x)
            case "↑": XCTAssertGreaterThanOrEqual(to.y, from.y)
            default: XCTAssertLessThanOrEqual(to.y, from.y)
            }
        }
    }

    /// The ring draws in accent, 2 pt wide, 6 pt outside the ring of the focused session.
    func test_A2_focusShowsAsAnAccentRingAtRPlusSix() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        let perf = try world.named("web-perf")
        scene.focused = perf
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: 1)
        let drawing = try XCTUnwrap(scene.drawing(of: perf))
        let center = scene.viewPoint(of: try XCTUnwrap(scene.position(of: perf)))
        let radius = (drawing.radius + 6) * Double(scene.pose.zoom)
        let pixel = headless.pixel(x: Int(center.x - radius), y: Int(Scenes.board.height - center.y))
        let accent = Tokens.accent
        XCTAssertEqual(pixel.red, accent.red, accuracy: 0.12)
        XCTAssertEqual(pixel.green, accent.green, accuracy: 0.12)
        XCTAssertEqual(pixel.blue, accent.blue, accuracy: 0.12)
        scene.focused = nil
        XCTAssertNil(scene.drawing(of: perf)?.focusRing)
    }
}
