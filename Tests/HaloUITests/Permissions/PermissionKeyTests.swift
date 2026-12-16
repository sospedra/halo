import HaloKit
import HaloUI
import XCTest

/// K9, K10 and K11 on the focused node or card, and A4: a habit key never allows a risky request.
@MainActor final class PermissionKeyTests: XCTestCase {
    private func board() throws -> (AskBoard, Core) {
        let world = try Scenes.world("needs-you")
        return (AskBoard(looks: TestLooks(), world: world), Core(world))
    }

    /// A4: ⌘↩ on rm -rf leaves the request pending, sends nothing to the provider, and the card shows the hint.
    func test_A4_commandReturnOnRiskyRequestStaysPending() throws {
        let (board, start) = try board()
        var core = start
        var sent: [Intent] = []
        board.send = { sent.append($0) }
        XCTAssertTrue(board.press("⌘↩", on: KeyFocus(node: NeedsYou.auth)))
        XCTAssertEqual(sent, [.decide(NeedsYou.risky, .allow(confirmed: false))])
        let effects = core.send(sent[0])
        XCTAssertEqual(core.world.permissions[NeedsYou.risky]?.state, "pending")
        XCTAssertEqual(effects.commands, [])
        board.apply(try XCTUnwrap(effects.patch))
        let row = try XCTUnwrap(board.request(of: NeedsYou.auth))
        XCTAssertEqual(row.hint, "This command needs a click or ⌥⌘↩")
        XCTAssertEqual(row.rule, "rm with -r or -f")
        XCTAssertEqual(AskContent.make(row.call, folder: row.folder), .command("rm -rf node_modules .next", folder: row.folder, description: nil))
    }

    /// A4: the inspector card shows the whole command, every line of it, from the tool input.
    func test_A4_riskyCardShowsTheFullCommand() throws {
        let command = "rm -rf build \\\n  && rm -rf .cache \\\n  && echo " + String(repeating: "x", count: 200)
        let call = ToolCall(id: ToolCallID("t1"), tool: "Bash", verb: .run, summary: "rm -rf build \\")
        let content = AskContent.make(call, folder: "/tmp/p", input: try input(["command": command, "description": "Clean"]))
        XCTAssertEqual(content, .command(command, folder: "/tmp/p", description: "Clean"))
    }

    func test_K9_commandReturnAllowsTheFocusedNodesRequest() throws {
        let (board, start) = try board()
        var core = start
        let intent = try XCTUnwrap(PermissionKeys.intent("⌘↩", on: KeyFocus(node: NeedsYou.perf), in: board.requests))
        XCTAssertEqual(intent, .decide(NeedsYou.fetch, .allow(confirmed: false)))
        let effects = core.send(intent)
        XCTAssertEqual(core.world.permissions[NeedsYou.fetch]?.state, "answered")
        XCTAssertEqual(effects.commands, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
        board.apply(try XCTUnwrap(effects.patch))
        XCTAssertNil(board.request(of: NeedsYou.perf))
    }

    /// K10 on a risky request allows it once. A risky command never gets a standing rule.
    func test_K10_optionCommandReturnAllowsARiskyRequestOnce() throws {
        let (board, start) = try board()
        var core = start
        let intent = try XCTUnwrap(PermissionKeys.intent("⌥⌘↩", on: KeyFocus(node: NeedsYou.auth), in: board.requests))
        XCTAssertEqual(intent, .decide(NeedsYou.risky, .allowAlways))
        XCTAssertEqual(core.send(intent).commands, [.decide(NeedsYou.risky, .allow(confirmed: true))])
        XCTAssertEqual(core.world.permissions[NeedsYou.risky]?.state, "answered")
    }

    func test_K10_optionCommandReturnAlwaysAllowsALowRiskRequest() throws {
        let (board, start) = try board()
        var core = start
        let intent = try XCTUnwrap(PermissionKeys.intent("⌥⌘↩", on: KeyFocus(node: NeedsYou.perf), in: board.requests))
        XCTAssertEqual(core.send(intent).commands, [.decide(NeedsYou.fetch, .allowAlways)])
    }

    func test_K11_commandDeleteDeniesTheFocusedRequest() throws {
        let (board, start) = try board()
        var core = start
        let intent = try XCTUnwrap(PermissionKeys.intent("⌘⌫", on: KeyFocus(node: NeedsYou.auth), in: board.requests))
        XCTAssertEqual(intent, .decide(NeedsYou.risky, .deny(message: nil, stop: false)))
        XCTAssertEqual(core.send(intent).commands, [.decide(NeedsYou.risky, .deny(message: nil, stop: false))])
    }

    /// A focused card, such as the inspector card, takes the key before the focused node.
    func test_K11_focusedCardTakesTheKeyBeforeTheFocusedNode() throws {
        let (board, _) = try board()
        let intent = PermissionKeys.intent("⌘⌫", on: KeyFocus(card: NeedsYou.fetch, node: NeedsYou.auth), in: board.requests)
        XCTAssertEqual(intent, .decide(NeedsYou.fetch, .deny(message: nil, stop: false)))
    }

    func test_K9_keyWithoutAPendingRequestSendsNothing() throws {
        let (board, _) = try board()
        var sent: [Intent] = []
        board.send = { sent.append($0) }
        let idle = board.world.nodes.values.first { board.request(of: $0.id) == nil }?.id
        XCTAssertFalse(board.press("⌘↩", on: KeyFocus(node: idle)))
        XCTAssertFalse(board.press("⌘↩", on: KeyFocus(node: nil)))
        XCTAssertFalse(board.press("⌘K", on: KeyFocus(node: NeedsYou.perf)))
        XCTAssertEqual(sent, [])
    }

    /// One small table holds the three keys, with the IDs and key equivalents of the spec.
    func test_K9_tableHoldsTheThreePermissionKeys() {
        XCTAssertEqual(PermissionKeys.table.map(\.id), ["K9", "K10", "K11"])
        XCTAssertEqual(PermissionKeys.table.map(\.keys), ["⌘↩", "⌥⌘↩", "⌘⌫"])
        XCTAssertEqual(PermissionKeys.row("⌘↩")?.decision, .allow(confirmed: false))
        XCTAssertEqual(PermissionKeys.row("⌥⌘↩")?.modifiers, [.option, .command])
    }
}
