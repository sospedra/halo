import Foundation
import HaloKit
import HaloUI
import XCTest

/// Focus terminal on a session with no terminal: the control is disabled and says why.
final class TerminalFocusTests: XCTestCase {
    static let at = Date(timeIntervalSince1970: 1_797_292_800)
    static let background = NodeID("claude-code/session/background")
    static let inTerminal = NodeID("claude-code/session/in-terminal")

    private func session(_ id: NodeID, terminal: TerminalRef?) -> Node {
        var node = Node(id: id, kind: .session, provider: ProviderID("claude-code"), project: ProjectID("/Users/dev/code/lantern"),
                        name: "lantern", state: "live.idle", since: Self.at)
        node.facts.pid = 4242
        node.facts.terminal = terminal
        return node
    }

    private var world: World {
        var world = World(at: Self.at)
        world.nodes[Self.background] = session(Self.background, terminal: nil)
        world.nodes[Self.inTerminal] = session(Self.inTerminal, terminal: TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "pane"))
        return world
    }

    private func focus(_ node: NodeID) -> [Effect] {
        let intent = Event(id: EventID("i1"), at: Self.at, provider: ProviderID("halo"), subject: node,
                           kind: .intent(.focusTerminal(node), from: SurfaceID(raw: "window")))
        return reduce(world, intent).1.filter { if case .focus = $0 { true } else { false } }
    }

    func test_backgroundSessionCannotFocusATerminal() {
        XCTAssertEqual(TerminalFocus.blocked(Self.background, in: world), "This session has no terminal window")
        XCTAssertEqual(focus(Self.background), [], "the intent of a disabled control focuses nothing")

        XCTAssertNil(TerminalFocus.blocked(Self.inTerminal, in: world))
        XCTAssertEqual(focus(Self.inTerminal), [.focus(TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "pane"))])
    }

    func test_focusTerminalTurnsOffWhenTheTerminalIsCleared() {
        let cleared = Event(id: EventID("m1"), at: Self.at, provider: ProviderID("system"), subject: Self.inTerminal,
                            kind: .measured(.terminal(nil)))
        let next = reduce(world, cleared).0
        XCTAssertEqual(TerminalFocus.blocked(Self.inTerminal, in: next), "This session has no terminal window")
        XCTAssertNil(TerminalFocus.blocked(Self.inTerminal, in: world))
    }

    func test_nodeTheWorldDoesNotHoldCannotFocusATerminal() {
        XCTAssertNotNil(TerminalFocus.blocked(NodeID("claude-code/session/gone"), in: world))
    }

    func test_onlyTheFocusActionNamesATerminal() throws {
        let page = try XCTUnwrap(InspectorPage.build(Self.background, in: world))
        XCTAssertEqual(page.actions.compactMap(\.terminal), [Self.background])
        XCTAssertNil(InspectorAction.reply(Self.background).terminal)
    }
}
