import HaloKit
import HaloUI
import XCTest

/// R3: one request shows on four surfaces, and the first answer from any of them retracts the others.
@MainActor final class PermissionSurfaceTests: XCTestCase {
    func test_R3_menuBarListsEveryPendingRequestOldestFirst() throws {
        let board = AskBoard(looks: TestLooks(), world: try Scenes.world("needs-you"))
        XCTAssertEqual(board.requests.map(\.id), [NeedsYou.risky, NeedsYou.fetch])
        XCTAssertEqual(board.requests.map(\.name), ["auth-statechart", "web-perf"])
        XCTAssertEqual(board.requests.map(\.isRisky), [true, false])
        XCTAssertEqual(board.request(of: NeedsYou.perf)?.call.summary, "https://web.dev/articles/lcp")
    }

    /// The first answer wins: after a click on Allow in the menu bar, no surface shows the request,
    /// and the notice is retracted.
    func test_R3_answerFromOneSurfaceRetractsTheOthers() throws {
        let world = try Scenes.world("needs-you")
        let board = AskBoard(looks: TestLooks(), world: world)
        var core = Core(world)
        let effects = core.send(.decide(NeedsYou.fetch, .allow(confirmed: true)), from: "menubar")
        XCTAssertEqual(effects.commands, [.decide(NeedsYou.fetch, .allow(confirmed: true))])
        XCTAssertTrue(effects.contains(.retract(NoticeID(NeedsYou.fetch.raw))))
        board.apply(try XCTUnwrap(effects.patch))
        XCTAssertEqual(board.requests.map(\.id), [NeedsYou.risky])
        XCTAssertNil(board.request(of: NeedsYou.perf))
    }

    /// A request the terminal answered first shows that on its card for 3 s, then leaves.
    func test_R3_terminalAnswerShowsForThreeSeconds() throws {
        var world = try Scenes.world("needs-you")
        world.permissions[NeedsYou.fetch]?.state = "answeredElsewhere"
        let since = try XCTUnwrap(world.permissions[NeedsYou.fetch]?.since)
        let board = AskBoard(looks: TestLooks(), world: world)
        XCTAssertEqual(board.answeredElsewhere(now: since.addingTimeInterval(2)).map(\.id), [NeedsYou.fetch])
        XCTAssertEqual(board.answeredElsewhere(now: since.addingTimeInterval(3)).map(\.id), [])
        XCTAssertNil(board.request(of: NeedsYou.perf))
    }

    /// The notice of a request: Allow and Deny. A risky request: Show and Deny. A button is a click, so Allow is confirmed.
    func test_R3_notificationButtonsAnswerTheirRequest() async throws {
        let base = SilentNotifier()
        let notifier = AnsweringNotifier(base)
        let safe = Notice(id: NoticeID(NeedsYou.fetch.raw), kind: .needsYou, title: "web-perf", body: "https://web.dev",
                          node: NeedsYou.perf, permission: NeedsYou.fetch, choices: [.allow, .deny])
        let risky = Notice(id: NoticeID(NeedsYou.risky.raw), kind: .needsYou, title: "auth-statechart", body: "rm -rf",
                           node: NeedsYou.auth, permission: NeedsYou.risky, choices: [.open, .deny])
        await notifier.post(safe)
        await notifier.post(risky)
        XCTAssertEqual(base.posted, [safe.id, risky.id])
        let allow = await notifier.answer(NoticeAction(notice: safe.id, choice: .allow))
        XCTAssertEqual(allow, .send(.decide(NeedsYou.fetch, .allow(confirmed: true))))
        let deny = await notifier.answer(NoticeAction(notice: risky.id, choice: .deny))
        XCTAssertEqual(deny, .send(.decide(NeedsYou.risky, .deny(message: nil, stop: false))))
        let show = await notifier.answer(NoticeAction(notice: risky.id, choice: .open))
        XCTAssertEqual(show, .show(NeedsYou.auth))
        await notifier.retract(safe.id)
        let late = await notifier.answer(NoticeAction(notice: safe.id, choice: .allow))
        XCTAssertNil(late)
        XCTAssertEqual(base.posted, [risky.id])
    }

    /// The pressed buttons arrive as answers, in order.
    func test_R3_notifierStreamsAnswersInOrder() async throws {
        let base = SilentNotifier()
        let notifier = AnsweringNotifier(base)
        let notice = Notice(id: NoticeID("n1"), kind: .needsYou, title: "web-perf", body: "fetch",
                            node: NeedsYou.perf, permission: NeedsYou.fetch, choices: [.allow, .deny])
        await notifier.post(notice)
        let answers = notifier.answers()
        base.press(NoticeAction(notice: notice.id, choice: .open))
        base.press(NoticeAction(notice: NoticeID("gone"), choice: .allow))
        base.press(NoticeAction(notice: notice.id, choice: .allow))
        base.finish()
        var received: [NoticeAnswer] = []
        for await answer in answers { received.append(answer) }
        XCTAssertEqual(received, [.show(NeedsYou.perf), .send(.decide(NeedsYou.fetch, .allow(confirmed: true)))])
    }

    /// Questions and plan approvals are not permission requests. Their card offers Focus terminal.
    func test_R3_questionWaitsInItsTerminal() throws {
        var world = try Scenes.world("needs-you")
        let question = ToolCall(id: ToolCallID("toolu_q1"), tool: "AskUserQuestion", verb: .other, summary: "Which database?")
        world.nodes[NeedsYou.perf]?.facts.tool = question
        world.nodes[NeedsYou.perf]?.facts.terminal = TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004")
        world.permissions[NeedsYou.fetch] = nil
        let board = AskBoard(looks: TestLooks(), world: world)
        XCTAssertEqual(board.waits.map(\.node), [NeedsYou.perf])
        let wait = try XCTUnwrap(board.wait(of: NeedsYou.perf))
        XCTAssertEqual(wait.call, question)
        XCTAssertTrue(wait.hasTerminal)
        XCTAssertEqual(AskText.waitTitle(wait.call), "Waiting on AskUserQuestion")
        XCTAssertNil(board.wait(of: NeedsYou.auth), "a node with a permission request shows the request, not a question")
        var core = Core(world)
        let effects = core.send(.focusTerminal(wait.node))
        XCTAssertTrue(effects.contains(.focus(TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004"))))
    }
}
