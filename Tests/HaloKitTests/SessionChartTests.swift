import HaloKit
import XCTest

/// Chart 1, row for row: state and event in, state and effects out.
final class SessionChartTests: XCTestCase {
    let chart = Charts.session
    let id = Kit.s1.raw

    func run(_ kind: EventKind, from state: StatePath, at seconds: TimeInterval = 0, _ node: Node? = nil)
        -> (state: StatePath, effects: [Effect], node: Node?) {
        let start = node ?? Kit.node(state: state)
        let result = Kit.step(chart, id, from: state, in: Kit.world(start), Kit.event(kind, start.id, at: seconds))
        return (result.state, result.effects, result.world.nodes[start.id])
    }

    // Row 1: (none) | appeared | live.idle
    func test_R2_appearedEntersLiveIdle() {
        let seed = NodeSeed(kind: .session, project: Kit.lantern)
        XCTAssertEqual(run(.appeared(seed), from: "").state, "live.idle")
    }

    // Row 2: live.idle, live.sleeping, dormant | turnStarted | live.working.thinking
    func test_R2_turnStartedEntersThinkingAndClearsErrorAndWake() {
        for from in ["live.idle", "live.sleeping", "dormant"] {
            var node = Kit.node(state: from)
            node.flags = [.error]
            node.facts.wake = Wake(at: Kit.at(600))
            let result = run(.turnStarted(TurnStart(summary: "go")), from: from, at: 5, node)
            XCTAssertEqual(result.state, "live.working.thinking", from)
            XCTAssertEqual(result.node?.flags, [], from)
            XCTAssertNil(result.node?.facts.wake, from)
            XCTAssertEqual(result.node?.turnStart, Kit.at(5), from)
        }
    }

    // Row 3: live.working.thinking | toolStarted | live.working.tool
    func test_R2_toolStartedInThinkingShowsTheCall() {
        let call = Kit.call("t1")
        let result = run(.toolStarted(call), from: "live.working.thinking")
        XCTAssertEqual(result.state, "live.working.tool")
        XCTAssertEqual(result.node?.facts.tool, call)
    }

    // Row 4: live.working.tool | toolStarted | live.working.tool, newest call shows
    func test_toolStartedInToolShowsTheNewestCall() {
        var node = Kit.node(state: "live.working.tool")
        node.facts.tool = Kit.call("t1")
        let newest = Kit.call("t2", "Read", .read, "README.md")
        let result = run(.toolStarted(newest), from: "live.working.tool", node)
        XCTAssertEqual(result.state, "live.working.tool")
        XCTAssertEqual(result.node?.facts.tool, newest)
        XCTAssertEqual(result.effects, [])
    }

    // Row 5: live.working.tool | toolEnded | thinking when open calls reach 0, else stay. Failure: error for 2 s
    func test_toolEndedLeavesToolWhenNoCallIsOpen() {
        let done = run(.toolEnded(ToolCallID("t1"), .ok("done")), from: "live.working.tool")
        XCTAssertEqual(done.state, "live.working.thinking")
        XCTAssertNil(done.node?.facts.tool)

        var busy = Kit.node(state: "live.working.tool")
        busy.inFlight = [Kit.call("t2")]
        let open = run(.toolEnded(ToolCallID("t1"), .ok("done")), from: "live.working.tool", busy)
        XCTAssertEqual(open.state, "live.working.tool")
        XCTAssertEqual(open.node?.facts.tool, Kit.call("t2"))
    }

    func test_R2_failedToolSetsTheErrorFlagForTwoSeconds() throws {
        let failed = run(.toolEnded(ToolCallID("t1"), .failed("exit 1")), from: "live.working.tool")
        XCTAssertEqual(failed.node?.flags, [.error])
        let timer = TimerID(chart: "session", instance: id, name: "toolError")
        XCTAssertEqual(failed.effects.started[timer], .seconds(2))

        var flagged = Kit.node(state: "live.working.thinking")
        flagged.flags = [.error]
        let cleared = run(.timer(timer), from: "live.working.thinking", flagged)
        XCTAssertEqual(cleared.state, "live.working.thinking")
        XCTAssertEqual(cleared.node?.flags, [])
    }

    // Row 6: live.* | blocked | live.blocked. Notify
    func test_R2_blockedOnAQuestionNeedsYouAndNotifies() throws {
        let question = Kit.call("t1", "AskUserQuestion", .other, "Which port?")
        let result = run(.blocked(.question(question)), from: "live.working.tool")
        XCTAssertEqual(result.state, "live.blocked")
        XCTAssertEqual(result.node?.facts.tool, question)
        let notice = try XCTUnwrap(result.effects.notices.first)
        XCTAssertEqual(notice.kind, .needsYou)
        XCTAssertEqual(notice.body, "Which port?")
        XCTAssertEqual(notice.node, Kit.s1)
    }

    func test_blockedOnAPermissionLeavesTheNoticeToChartTwo() {
        let request = PermissionRequest(id: PermissionID("p1"), call: Kit.call("t1"))
        let result = run(.blocked(.permission(request)), from: "live.working.thinking")
        XCTAssertEqual(result.state, "live.blocked")
        XCTAssertEqual(result.effects.notices, [])
    }

    // Row 7: live.blocked | unblocked, toolEnded, turnStarted | live.working.thinking. Retract the notice
    func test_unblockingReturnsToThinkingAndRetracts() {
        let kinds: [EventKind] = [.unblocked, .toolEnded(ToolCallID("t1"), .ok("done")), .turnStarted(TurnStart(summary: "go"))]
        for kind in kinds {
            let result = run(kind, from: "live.blocked")
            XCTAssertEqual(result.state, "live.working.thinking", kind.name)
            XCTAssertEqual(result.effects.retracted, [NoticeID("\(id)/needsYou")], kind.name)
        }
    }

    // Row 8: live.* | turnEnded(.ok), turnEnded(.interrupted) | live.idle. Notify after 30 s or more
    func test_R2_turnEndedReturnsToIdleAndNotifiesALongTurn() {
        var node = Kit.node(state: "live.working.tool")
        node.turnStart = Kit.t0
        node.inFlight = [Kit.call("t1")]
        let long = run(.turnEnded(.ok), from: "live.working.tool", at: 30, node)
        XCTAssertEqual(long.state, "live.idle")
        XCTAssertEqual(long.effects.notices.map(\.kind), [.turnFinished])
        XCTAssertEqual(long.node?.inFlight, [])

        let short = run(.turnEnded(.interrupted), from: "live.working.thinking", at: 29, node)
        XCTAssertEqual(short.state, "live.idle")
        XCTAssertEqual(short.effects.notices, [])
    }

    // Row 9: live.* | turnEnded(.failed) | live.idle, error flag set. Notify
    func test_R2_failedTurnSetsTheErrorFlagAndNotifies() {
        let result = run(.turnEnded(.failed("rate limited")), from: "live.working.thinking")
        XCTAssertEqual(result.state, "live.idle")
        XCTAssertEqual(result.node?.flags, [.error])
        XCTAssertEqual(result.effects.notices.map(\.kind), [.error])
        XCTAssertEqual(result.effects.notices.first?.body, "rate limited")
    }

    // Row 10: live.idle | slept | live.sleeping. Set facts.wake. Timer for the wake time plus 60 s
    func test_R15_sleptSetsTheNextRunAndItsTimer() {
        let wake = Wake(at: Kit.at(600), every: 600)
        let result = run(.slept(wake), from: "live.idle")
        XCTAssertEqual(result.state, "live.sleeping")
        XCTAssertEqual(result.node?.facts.wake, wake)
        XCTAssertEqual(result.effects.started[TimerID(chart: "session", instance: id, name: "wake")], .seconds(660))
    }

    // Row 11: live.sleeping | slept | live.sleeping. Replace facts.wake and the timer
    func test_sleptAgainReplacesTheWakeAndTheTimer() {
        let timer = TimerID(chart: "session", instance: id, name: "wake")
        let wake = Wake(at: Kit.at(1200))
        let result = run(.slept(wake), from: "live.sleeping", at: 600)
        XCTAssertEqual(result.state, "live.sleeping")
        XCTAssertEqual(result.node?.facts.wake, wake)
        XCTAssertEqual(result.effects.cancelled, [timer])
        XCTAssertEqual(result.effects.started[timer], .seconds(660))
    }

    // Row 12: live.sleeping | timer | live.idle. Clear facts.wake
    func test_wakeTimerReturnsToIdle() {
        var node = Kit.node(state: "live.sleeping")
        node.facts.wake = Wake(at: Kit.at(600))
        let timer = TimerID(chart: "session", instance: id, name: "wake")
        let result = run(.timer(timer), from: "live.sleeping", at: 660, node)
        XCTAssertEqual(result.state, "live.idle")
        XCTAssertNil(result.node?.facts.wake)
    }

    // Row 13: live.* | vanished | dormant
    func test_R2_vanishedSessionTurnsDormant() {
        for from in ["live.idle", "live.working.tool", "live.blocked", "live.sleeping"] {
            XCTAssertEqual(run(.vanished, from: from).state, "dormant", from)
        }
    }

    // Row 13b: live.* | vanished, subagent | ended. The subagent ran in its owner's process
    func test_subagentNeverSleepsOrTurnsDormant() {
        let subagent = Kit.node(Kit.sub, .subagent, state: "live.idle", owner: Kit.s1)
        let step = { (kind: EventKind) in Kit.step(self.chart, Kit.sub.raw, from: "live.idle", in: Kit.world(subagent), Kit.event(kind, Kit.sub)).state }
        XCTAssertEqual(step(.vanished), "ended")
        XCTAssertEqual(step(.slept(Wake(at: Kit.at(60)))), "live.idle")
    }

    // Row 14: dormant | appeared | live.idle
    func test_dormantSessionReturnsOnAppeared() {
        let seed = NodeSeed(kind: .session, project: Kit.lantern)
        XCTAssertEqual(run(.appeared(seed), from: "dormant").state, "live.idle")
    }

    // Row 15: live.*, dormant | ended | ended. The final state ignores every later event
    func test_endedIsFinal() {
        XCTAssertEqual(run(.ended, from: "live.working.tool").state, "ended")
        XCTAssertEqual(run(.ended, from: "dormant").state, "ended")
        XCTAssertEqual(run(.turnStarted(TurnStart(summary: "go")), from: "ended").state, "ended")
    }
}
