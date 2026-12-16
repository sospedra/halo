import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// A2: the whole graph works from the keyboard, and focus shows as a 2 pt accent ring at R + 6.
@MainActor final class KeyboardTests: XCTestCase {
    /// The window's keys as the chart reads them, with the focus map of the scene's layout.
    @MainActor private struct Walk {
        let model: ShellModel
        let scene: GraphScene
        let headless: Headless

        func press(_ key: String) {
            let points = Dictionary(uniqueKeysWithValues: model.world.nodes.keys.compactMap { id in scene.position(of: id).map { (id, $0) } })
            model.update(FocusMap.make(model.world, looks: model.looks, points: points))
            model.handle(.key(key))
            scene.focused = model.ui.focusedNode
        }
    }

    private func walk(_ world: World) throws -> Walk {
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        let model = ShellModel(looks: TestLooks())
        model.show(world)
        return Walk(model: model, scene: scene, headless: headless)
    }

    /// ⌘J reaches the oldest request, ⌘J again the next, then ⌘↩ answers it. No pointer event takes part:
    /// the key goes through the window's key equivalents, as a person's key press would.
    func test_A2_keyboardWalkAnswersAPermission() throws {
        let world = try Scenes.world("needs-you")
        let walk = try walk(world)
        walk.press(UIKeys.needsYou)
        XCTAssertEqual(walk.scene.focused, NeedsYou.auth)
        walk.press(UIKeys.needsYou)
        XCTAssertEqual(walk.scene.focused, NeedsYou.perf)
        let ring = try XCTUnwrap(walk.scene.drawing(of: NeedsYou.perf)?.focusRing)
        XCTAssertEqual(ring, try XCTUnwrap(walk.scene.drawing(of: NeedsYou.perf)).radius + 6, accuracy: 1e-9)

        let board = AskBoard(looks: TestLooks(), world: world)
        var sent: [Intent] = []
        board.send = { sent.append($0) }
        let keys = KeyWindow(Color.clear.permissionKeys(board) { KeyFocus(node: walk.scene.focused) })
        XCTAssertTrue(keys.press("\r", keyCode: 36, modifiers: .command))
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
        let walk = try walk(world)
        walk.press(UIKeys.next)
        let first = try XCTUnwrap(walk.scene.focused)
        XCTAssertEqual(world.nodes[first]?.name, "auth-statechart", "Tab starts at what needs you")
        walk.press(UIKeys.next)
        XCTAssertEqual(world.nodes[try XCTUnwrap(walk.scene.focused)]?.name, "vitest", "then errors")
        for arrow in [UIKeys.left, UIKeys.right, UIKeys.up, UIKeys.down] {
            let before = try XCTUnwrap(walk.scene.focused)
            walk.press(arrow)
            let after = try XCTUnwrap(walk.scene.focused)
            let (from, to) = (try XCTUnwrap(walk.scene.position(of: before)), try XCTUnwrap(walk.scene.position(of: after)))
            switch arrow {
            case UIKeys.left: XCTAssertLessThanOrEqual(to.x, from.x)
            case UIKeys.right: XCTAssertGreaterThanOrEqual(to.x, from.x)
            case UIKeys.up: XCTAssertGreaterThanOrEqual(to.y, from.y)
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
        let perf = try world.id("web-perf")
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

/// An offscreen window that takes key equivalents, as the app's window does.
@MainActor final class KeyWindow {
    let window: NSWindow
    let host: NSView

    init(_ content: some View) {
        host = NSHostingView(rootView: content.frame(width: 200, height: 100))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    /// A key down with modifiers, sent as AppKit sends a key equivalent. True when a control took it.
    func press(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode
        ) else { return false }
        return window.performKeyEquivalent(with: event)
    }
}
