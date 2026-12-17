import HaloKit
import XCTest

/// Chart 2, row for row.
final class PermissionChartTests: XCTestCase {
    let chart = Charts.permission
    let pid = PermissionID("claude-code/permission/p1")
    let rm = Kit.call("t1", "Bash", .run, "rm -rf build")
    let build = Kit.call("t1", "Bash", .run, "swift build")

    func world(risk: Risk, state: StatePath = "pending") -> World {
        var world = Kit.world(Kit.node(state: "live.blocked"))
        let call = risk == .low ? build : rm
        world.permissions[pid] = Permission(id: pid, node: Kit.s1, call: call, risk: risk, state: state, since: Kit.t0)
        return world
    }

    func run(_ kind: EventKind, from state: StatePath = "pending", risk: Risk = .low) -> (state: StatePath, effects: [Effect]) {
        let result = Kit.step(chart, pid.raw, from: state, in: world(risk: risk, state: state), Kit.event(kind))
        return (result.state, result.effects)
    }

    func decide(_ decision: Decision, risk: Risk) -> (state: StatePath, effects: [Effect]) {
        run(.intent(.decide(pid, decision), from: SurfaceID("window")), risk: risk)
    }

    // Row 1: (none) | blocked(.permission) | pending. Notice with actions
    func test_R3_blockedOnAPermissionPostsANoticeWithActions() throws {
        let request = PermissionRequest(id: pid, call: build)
        let result = run(.blocked(.permission(request)), from: "")
        XCTAssertEqual(result.state, "pending")
        let notice = try XCTUnwrap(result.effects.notices.first)
        XCTAssertEqual(notice.permission, pid)
        XCTAssertEqual(notice.choices, [.allow, .deny])
        XCTAssertEqual(notice.body, "swift build")
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, pid.raw, "pending")], .seconds(600))
    }

    func test_A4_riskyRequestNoticeOffersShowAndDenyOnly() throws {
        let request = PermissionRequest(id: pid, call: rm)
        let result = run(.blocked(.permission(request)), from: "", risk: .high(rule: "rm -r or -f"))
        XCTAssertEqual(try XCTUnwrap(result.effects.notices.first).choices, [.open, .deny])
    }

    // Row 2: pending | allow(confirmed: false), risk low | answered. command(decide). Retract
    func test_R3_quickAllowOnALowRiskRequestAnswers() {
        let result = decide(.allow(confirmed: false), risk: .low)
        XCTAssertEqual(result.state, "answered")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .allow(confirmed: false))])
        XCTAssertEqual(result.effects.retracted, [NoticeID(pid.raw)])
    }

    // Row 3: pending | allow(confirmed: false), risk high | pending. Publish a hint
    func test_A4_quickAllowOnARiskyRequestStaysPendingWithAHint() {
        let result = decide(.allow(confirmed: false), risk: .high(rule: "rm -r or -f"))
        XCTAssertEqual(result.state, "pending")
        XCTAssertEqual(result.effects.commands, [])
        XCTAssertEqual(result.effects.patches.first?.hints[pid], "This command needs a click or ⌥⌘↩")
    }

    // Row 4: pending | allow(confirmed: true) | answered
    func test_A4_clickAllowsARiskyRequest() {
        let result = decide(.allow(confirmed: true), risk: .high(rule: "rm -r or -f"))
        XCTAssertEqual(result.state, "answered")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .allow(confirmed: true))])
    }

    // Row 5: pending | allowAlways, risk low | answered. command(decide)
    func test_R3_allowAlwaysOnALowRiskRequest() {
        let result = decide(.allowAlways, risk: .low)
        XCTAssertEqual(result.state, "answered")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .allowAlways)])
    }

    // Row 6: pending | allowAlways, risk high | answered. Allowed once
    func test_A4_allowAlwaysOnARiskyRequestAllowsOnce() {
        let result = decide(.allowAlways, risk: .high(rule: "rm -r or -f"))
        XCTAssertEqual(result.state, "answered")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .allow(confirmed: true))])
    }

    // Row 7: pending | deny | answered
    func test_R3_denyAnswers() {
        let result = decide(.deny(message: "no", stop: true), risk: .low)
        XCTAssertEqual(result.state, "answered")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .deny(message: "no", stop: true))])
    }

    // Row 8: pending | pass | passed. The agent shows its own dialog
    func test_R3_passHandsTheRequestToTheAgent() {
        let result = decide(.pass, risk: .high(rule: "sudo"))
        XCTAssertEqual(result.state, "passed")
        XCTAssertEqual(result.effects.commands, [.decide(pid, .pass)])
        XCTAssertEqual(result.effects.retracted, [NoticeID(pid.raw)])
    }

    // Row 9: pending | unblocked, or toolEnded for the same call | answeredElsewhere. Retract
    func test_R3_answerInTheTerminalRetracts() {
        XCTAssertEqual(run(.unblocked).state, "answeredElsewhere")
        let ended = run(.toolEnded(ToolCallID("t1"), .ok("done")))
        XCTAssertEqual(ended.state, "answeredElsewhere")
        XCTAssertEqual(ended.effects.retracted, [NoticeID(pid.raw)])
        XCTAssertEqual(run(.toolEnded(ToolCallID("other"), .ok("done"))).state, "pending")
    }

    // Row 10: answered | commandEnded(.refused) | answeredElsewhere
    func test_refusedDecisionMeansTheTerminalAnsweredFirst() {
        let refused = EventKind.commandEnded(.decide(pid, .allow(confirmed: true)), .refused("closed"))
        XCTAssertEqual(run(refused, from: "answered").state, "answeredElsewhere")
        let done = EventKind.commandEnded(.decide(pid, .allow(confirmed: true)), .done)
        XCTAssertEqual(run(done, from: "answered").state, "answered")
    }

    // Row 11: pending | after 600 s | expired. Retract
    func test_unansweredRequestExpiresAfterTenMinutes() {
        let result = run(.timer(Kit.afterTimer(chart, pid.raw, "pending")))
        XCTAssertEqual(result.state, "expired")
        XCTAssertEqual(result.effects.retracted, [NoticeID(pid.raw)])
    }

    // Row 12: pending | Core enters draining, or the provider link leaves hooked | dropped
    func test_R3_requestDropsWhenCoreDrainsOrHooksGoAway() {
        var draining = world(risk: .low)
        draining.core = "draining"
        let quit = Kit.event(.lifecycle(.quitRequested), provider: Kit.halo)
        XCTAssertEqual(Kit.step(chart, pid.raw, from: "pending", in: draining, quit).state, "dropped")
        XCTAssertEqual(run(.providerChanged("hookless")).state, "dropped")
        XCTAssertEqual(run(.providerChanged("hooked")).state, "pending")
    }

    // Row 12b: pending | lifecycle(.loaded): a restart lost the held connection | dropped. Retract
    func test_requestDropsWhenARestartLoads() {
        let loaded = run(.lifecycle(.loaded))
        XCTAssertEqual(loaded.state, "dropped")
        XCTAssertEqual(loaded.effects.retracted, [NoticeID(pid.raw)])
        XCTAssertEqual(run(.lifecycle(.caughtUp)).state, "pending")
    }
}
