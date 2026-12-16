import HaloKit
import XCTest

/// The reducer: routing, derived nodes, edge traffic, notice rules and patches. No I/O, no clock.
final class ReducerTests: XCTestCase {
    let core = NodeID("halo/core")

    func live() -> World { Kit.live() }
}

extension Kit {
    /// A World where Core is live, Claude Code is hooked and Halo owns its notifications.
    static func live() -> World {
        let core = NodeID("halo/core")
        let start: [Event] = [
            Kit.event(.lifecycle(.launched), core, provider: Kit.halo, id: "l1"),
            Kit.event(.lifecycle(.loaded), core, provider: Kit.halo, id: "l2"),
            Kit.event(.providerChanged("hooked"), core, id: "l3"),
            Kit.event(.agentNotifies(false), core, id: "l4"),
            Kit.event(.lifecycle(.caughtUp), core, provider: Kit.halo, id: "l5"),
        ]
        return start.reduce(World(at: Kit.t0)) { reduce($0, $1).0 }
    }
}

extension ReducerTests {
    func play(_ events: [Event], from world: World) -> (World, [Effect]) {
        events.reduce((world, [Effect]())) { result, event in
            let (next, effects) = reduce(result.0, event)
            return (next, effects)
        }
    }

    func appear(_ id: NodeID, _ kind: NodeKind = .session, owner: NodeID? = nil, hints: NameHints, at seconds: TimeInterval = 1) -> Event {
        Kit.event(.appeared(NodeSeed(kind: kind, project: Kit.lantern, owner: owner, hints: hints)), id, at: seconds, id: "a-\(id.raw)")
    }

    func test_R2_appearedSessionIsNamedColoredAndPublished() throws {
        let (world, effects) = reduce(live(), appear(Kit.s1, hints: NameHints(prompt: "cut LCP under 2 s", folder: "lantern")))
        let node = try XCTUnwrap(world.nodes[Kit.s1])
        XCTAssertEqual(node.state, "live.idle")
        XCTAssertEqual(node.name, "cut-lcp-under")
        XCTAssertEqual(world.colors[Kit.s1], .sierra)
        guard case .persist = effects.first, case .publish(let patch) = effects.dropFirst().first else { return XCTFail("\(effects)") }
        XCTAssertEqual(patch.nodes.map(\.id), [Kit.s1])
        XCTAssertEqual(patch.colors, [Kit.s1: .sierra])
    }

    func test_namesStayUniqueInAProjectAndTheChosenNameWins() {
        var world = live()
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        world = reduce(world, appear(Kit.s2, hints: NameHints(title: "web-perf"))).0
        XCTAssertEqual(world.nodes[Kit.s2]?.name, "web-perf-2")
        world = reduce(world, Kit.intent(.rename(Kit.s2, "perf-check"), subject: Kit.s2)).0
        XCTAssertEqual(world.nodes[Kit.s2]?.name, "perf-check")
        world = reduce(world, Kit.event(.measured(.agentName("lcp")), Kit.s2, id: "m1")).0
        XCTAssertEqual(world.nodes[Kit.s2]?.name, "perf-check")
    }

    func test_subagentGetsAnOwnsEdgeAndEndsWithItsOwner() {
        var world = live()
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        world = reduce(world, appear(Kit.sub, .subagent, owner: Kit.s1, hints: NameHints(title: "lcp-audit"), at: 2)).0
        let owns = EdgeID(from: Kit.s1, to: Kit.sub, kind: .owns)
        XCTAssertEqual(world.edges[owns]?.volume, 1)
        XCTAssertNil(world.colors[Kit.sub])
        world = reduce(world, Kit.event(.turnEnded(.ok), at: 3, id: "t1")).0
        XCTAssertEqual(world.nodes[Kit.sub]?.state, "live.idle", "an async subagent outlives its owner's turn")
        world = reduce(world, Kit.event(.ended, at: 4, id: "x1")).0
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "ended")
        XCTAssertEqual(world.nodes[Kit.sub]?.state, "ended")
    }

    func test_serverCallsMakeAConnectionNode() throws {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        world = reduce(world, Kit.event(.turnStarted(TurnStart(summary: "go")), at: 2, id: "t1")).0
        let call = Kit.call("c1", "mcp__linear__get_issue", .call, "LAN-204", server: "linear")
        world = reduce(world, Kit.event(.toolStarted(call), at: 3, id: "c1s")).0
        let server = try XCTUnwrap(world.nodes.values.first { $0.kind == .connection })
        XCTAssertEqual(server.name, "linear")
        XCTAssertEqual(server.state, "calling")
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.working.tool")
        world = reduce(world, Kit.event(.toolEnded(ToolCallID("c1"), .ok("done")), at: 4, id: "c1e")).0
        XCTAssertEqual(world.nodes[server.id]?.state, "ready")
        XCTAssertEqual(world.nodes[server.id]?.facts.calls, 1)
        XCTAssertEqual(world.edges[EdgeID(from: Kit.s1, to: server.id, kind: .uses)]?.volume, 1)
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.working.thinking")
        world = reduce(world, Kit.event(.ended, at: 5, id: "x1")).0
        XCTAssertEqual(world.nodes[server.id]?.state, "gone", "every caller ended")
    }

    func test_writtenDocumentBecomesAnArtifactAndCodeDoesNot() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        world = reduce(world, Kit.event(.turnStarted(TurnStart(summary: "go")), at: 2, id: "t1")).0
        let doc = "/Users/dev/code/lantern/docs/plan.md"
        let code = "/Users/dev/code/lantern/src/app.ts"
        for (n, path) in [doc, code].enumerated() {
            let call = Kit.call("w\(n)", "Write", .write, path, paths: [path])
            world = reduce(world, Kit.event(.toolStarted(call), at: 3, id: "ws\(n)")).0
            world = reduce(world, Kit.event(.toolEnded(call.id, .ok("done")), at: 4, id: "we\(n)")).0
        }
        let artifact = NodeID("claude-code/artifact/\(doc)")
        XCTAssertEqual(world.nodes[artifact]?.state, "fresh")
        XCTAssertEqual(world.nodes[artifact]?.facts.path, doc)
        XCTAssertEqual(world.edges[EdgeID(from: Kit.s1, to: artifact, kind: .owns)]?.volume, 1)
        XCTAssertNil(world.nodes[NodeID("claude-code/artifact/\(code)")])
        XCTAssertEqual(world.paths[code], [Kit.s1])
    }

    func test_fileTwoSessionsTouchBecomesAnArtifact() {
        var world = live()
        for (id, n) in [(Kit.s1, 1), (Kit.s2, 2)] {
            world = reduce(world, appear(id, hints: NameHints(title: "s\(n)"))).0
            world = reduce(world, Kit.event(.turnStarted(TurnStart(summary: "go")), id, at: 2, id: "t\(n)")).0
        }
        let path = "/Users/dev/code/lantern/src/app.ts"
        let read = Kit.call("r1", "Read", .read, path, paths: [path])
        world = reduce(world, Kit.event(.toolStarted(read), Kit.s1, at: 3, id: "rs")).0
        world = reduce(world, Kit.event(.toolEnded(read.id, .ok("done")), Kit.s1, at: 4, id: "re")).0
        let write = Kit.call("w1", "Edit", .write, path, paths: [path])
        world = reduce(world, Kit.event(.toolStarted(write), Kit.s2, at: 5, id: "ws")).0
        world = reduce(world, Kit.event(.toolEnded(write.id, .ok("done")), Kit.s2, at: 6, id: "we")).0
        let artifact = NodeID("claude-code/artifact/\(path)")
        XCTAssertEqual(world.nodes[artifact]?.owner, Kit.s2)
        XCTAssertNil(world.paths[path])
        XCTAssertNotEqual(world.colors[Kit.s1], world.colors[Kit.s2])
    }

    func test_R3_permissionRequestIsClassifiedAndAnsweredThroughTheChart() throws {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let pid = PermissionID("claude-code/permission/p1")
        let request = PermissionRequest(id: pid, call: Kit.call("t1", "Bash", .run, "rm -rf dist"))
        var effects: [Effect]
        (world, effects) = reduce(world, Kit.event(.blocked(.permission(request)), at: 2, id: "b1"))
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.blocked")
        XCTAssertEqual(world.permissions[pid]?.risk, .high(rule: "rm with -r or -f"))
        XCTAssertEqual(effects.notices.map(\.choices), [[.open, .deny]])

        (world, effects) = reduce(world, Kit.intent(.decide(pid, .allow(confirmed: false)), at: 3))
        XCTAssertEqual(world.permissions[pid]?.state, "pending")
        XCTAssertEqual(effects.patches.first?.hints[pid], "This command needs a click or ⌥⌘↩")

        (world, effects) = reduce(world, Kit.intent(.decide(pid, .allowAlways), at: 4, id: "i2"))
        XCTAssertEqual(world.permissions[pid]?.state, "answered")
        XCTAssertEqual(effects.filter { if case .command = $0 { true } else { false } },
                       [.command(Kit.claude, .decide(pid, .allow(confirmed: true)))])
        XCTAssertEqual(effects.retracted, [NoticeID(pid.raw)])
    }

    func test_R3_hooklessLinkDropsPendingRequests() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let pid = PermissionID("p1")
        world = reduce(world, Kit.event(.blocked(.permission(PermissionRequest(id: pid, call: Kit.call("t1")))), at: 2, id: "b1")).0
        world = reduce(world, Kit.event(.providerChanged("hookless"), core, at: 3, id: "h1")).0
        XCTAssertEqual(world.providers[Kit.claude], "hookless")
        XCTAssertEqual(world.permissions[pid]?.state, "dropped")
    }

    func test_R12_noNoticeOutsideLive() {
        var world = World(at: Kit.t0)
        world = reduce(world, Kit.event(.agentNotifies(false), core, id: "n1")).0
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let (_, effects) = reduce(world, Kit.event(.turnEnded(.failed("crash")), at: 2, id: "f1"))
        XCTAssertEqual(effects.notices, [])
        XCTAssertEqual(world.notices[Kit.claude], "haloOwns")
    }

    func test_R4_haloPostsNothingWhileTheAgentOwnsNotifications() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        XCTAssertEqual(reduce(world, Kit.event(.turnEnded(.failed("crash")), at: 2, id: "f1")).1.notices.count, 1)
        world = reduce(world, Kit.event(.agentNotifies(true), core, at: 2, id: "n2")).0
        XCTAssertEqual(world.notices[Kit.claude], "agentOwns")
        XCTAssertEqual(reduce(world, Kit.event(.turnEnded(.failed("crash")), at: 3, id: "f2")).1.notices, [])
    }

    func test_R4_choosingHaloAsksTheProviderAndIsStored() {
        var world = reduce(live(), Kit.event(.agentNotifies(true), core, id: "n2")).0
        let (next, effects) = reduce(world, Kit.intent(.set(Setting(key: "notifications.owner", value: .text("halo")))))
        world = next
        XCTAssertEqual(world.settings["notifications.owner"], .text("halo"))
        XCTAssertEqual(effects.commands, [.ownNotifications(true)])
        world = reduce(world, Kit.event(.agentNotifies(false), core, at: 1, id: "n3")).0
        XCTAssertEqual(world.notices[Kit.claude], "haloOwns")
        let (_, quit) = reduce(world, Kit.event(.lifecycle(.quitRequested), core, at: 2, provider: Kit.halo, id: "q1"))
        XCTAssertEqual(quit.commands, [.ownNotifications(false)])
    }

    func test_mutedNodeAndSwitchedOffKindPostNothing() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let failed = Kit.event(.turnEnded(.failed("crash")), at: 2, id: "f1")
        world.settings["notifications.error"] = .bool(false)
        XCTAssertEqual(reduce(world, failed).1.notices, [])
        world.settings["notifications.error"] = .bool(true)
        world.muted = [.project(Kit.lantern)]
        XCTAssertEqual(reduce(world, failed).1.notices, [])
    }

    func test_R8_messageEndsPairOnATalksEdge() {
        var world = live()
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "a"))).0
        world = reduce(world, appear(Kit.s2, hints: NameHints(title: "b"))).0
        let end = MessageEnd(hash: Chat.hash("hello"), summary: "hello", peer: Kit.s2)
        world = reduce(world, Kit.event(.messageSent(end), at: 2, id: "m1")).0
        let line = EdgeID(from: Kit.s1, to: Kit.s2, kind: .talks)
        XCTAssertEqual(world.edges[line]?.state, "travelling")
        XCTAssertNotEqual(world.colors[Kit.s1], world.colors[Kit.s2])
        let back = MessageEnd(hash: end.hash, summary: "hello", peer: Kit.s1)
        world = reduce(world, Kit.event(.messageReceived(back), Kit.s2, at: 4, id: "m2")).0
        XCTAssertEqual(world.edges[line]?.state, "delivered")
        XCTAssertEqual(world.edges[line]?.volume, 1)
    }

    func test_R8_nextDeliveredMessageEndsARefusal() {
        var world = live()
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "a"))).0
        world = reduce(world, appear(Kit.s2, hints: NameHints(title: "b"))).0
        let line = EdgeID(from: Kit.s1, to: Kit.s2, kind: .talks)
        let first = MessageEnd(hash: Chat.hash("one"), summary: "one", peer: Kit.s2)
        world = reduce(world, Kit.event(.messageSent(first), at: 2, id: "m1")).0
        world = reduce(world, Kit.event(.messageRefused(first), at: 3, id: "m2")).0
        XCTAssertEqual(world.edges[line]?.state, "refused")
        let second = MessageEnd(hash: Chat.hash("two"), summary: "two", peer: Kit.s2)
        world = reduce(world, Kit.event(.messageSent(second), at: 4, id: "m3")).0
        world = reduce(world, Kit.event(.messageReceived(MessageEnd(hash: second.hash, summary: "two", peer: Kit.s1)), Kit.s2, at: 5, id: "m4")).0
        XCTAssertEqual(world.edges[line]?.state, "delivered")
        let stale = TimerID(chart: "message", instance: Msg.instance(line, first.hash), name: "after:refused:0")
        world = reduce(world, Kit.event(.timer(stale), at: 600, provider: Kit.halo, id: "m5")).0
        XCTAssertEqual(world.edges[line]?.state, "delivered", "the old message's timer changes nothing")
    }

    func test_edgeVolumeCountsTheLastHourByEventTime() {
        var world = live()
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "a"))).0
        world = reduce(world, appear(Kit.s2, hints: NameHints(title: "b"))).0
        let line = EdgeID(from: Kit.s1, to: Kit.s2, kind: .talks)
        for n in 0..<6 {
            let end = MessageEnd(hash: Chat.hash("m\(n)"), summary: "m\(n)", peer: Kit.s2)
            let seconds = TimeInterval(n * 600)
            world = reduce(world, Kit.event(.messageSent(end), at: seconds, id: "s\(n)")).0
            world = reduce(world, Kit.event(.messageReceived(MessageEnd(hash: end.hash, summary: "", peer: Kit.s1)), Kit.s2, at: seconds + 1, id: "r\(n)")).0
        }
        XCTAssertEqual(world.edges[line]?.volume, 6, "six messages, ten minutes apart")
        world = reduce(world, Kit.event(.measured(.cost(1)), at: 3000 + 3601, id: "late")).0
        XCTAssertEqual(world.edges[line]?.volume, 0, "an hour of silence")
    }

    func test_R7_ownersNextTurnClearsAFailedProcess() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let pid = NodeID("system/process/7")
        let seed = NodeSeed(kind: .process, project: Kit.lantern, owner: Kit.s1, hints: NameHints(prompt: "vitest"))
        world = reduce(world, Kit.event(.appeared(seed), pid, at: 2, provider: ProviderID("system"), id: "p1")).0
        XCTAssertEqual(world.nodes[pid]?.name, "vitest")
        XCTAssertNotNil(world.edges[EdgeID(from: Kit.s1, to: pid, kind: .owns)])
        world = reduce(world, Kit.event(.measured(.ports([5173])), pid, at: 3, provider: ProviderID("system"), id: "p2")).0
        XCTAssertEqual(world.nodes[pid]?.state, "listening")
        XCTAssertEqual(world.nodes[pid]?.facts.ports, [5173])
        world = reduce(world, Kit.event(.exited(status: 1), pid, at: 4, provider: ProviderID("system"), id: "p3")).0
        XCTAssertEqual(world.nodes[pid]?.state, "exited.failed")
        world = reduce(world, Kit.event(.turnStarted(TurnStart(summary: "fix it")), at: 5, id: "t2")).0
        XCTAssertEqual(world.nodes[pid]?.state, "gone")
    }

    func test_R15_firstGlanceReadingsLandInFacts() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let readings: [Reading] = [
            .tasks(TaskProgress(done: 3, total: 7)), .lines(LineChange(added: 128, removed: 40)), .cost(1.84),
            .branch("feat/lcp-budget"), .review(Review(number: 812, checks: .passed)), .context(0.62), .compacting(true),
        ]
        for (n, reading) in readings.enumerated() { world = reduce(world, Kit.event(.measured(reading), at: 2, id: "m\(n)")).0 }
        let node = world.nodes[Kit.s1]
        XCTAssertEqual(node?.facts.tasks, TaskProgress(done: 3, total: 7))
        XCTAssertEqual(node?.facts.lines, LineChange(added: 128, removed: 40))
        XCTAssertEqual(node?.facts.cost, 1.84)
        XCTAssertEqual(node?.facts.review?.number, 812)
        XCTAssertEqual(node?.flags, [.compacting])
        XCTAssertEqual(node?.state, "live.idle", "a reading never changes state")
        world = reduce(world, Kit.event(.slept(Wake(at: Kit.at(600), every: 600)), at: 3, id: "z")).0
        XCTAssertEqual(world.nodes[Kit.s1]?.facts.wake?.at, Kit.at(600))
    }

    func test_R15_wakeTimerFromTheRuntimeEndsTheSleep() {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "pr-watch"))).0
        world = reduce(world, Kit.event(.slept(Wake(at: Kit.at(600))), at: 2, id: "z")).0
        let wake = TimerID(chart: "session", instance: Kit.s1.raw, name: "wake")
        world = reduce(world, Kit.event(.timer(wake), at: 660, provider: Kit.halo, id: "w")).0
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.idle")
        XCTAssertNil(world.nodes[Kit.s1]?.facts.wake)
    }

    func test_composerMessageIsDeliveredByTheTurnThatCarriesIt() throws {
        var world = reduce(live(), appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        var effects: [Effect]
        (world, effects) = reduce(world, Kit.intent(.send(Kit.s1, text: "run the tests", mentions: []), at: 2, id: "send1"))
        XCTAssertEqual(effects.commands, [.deliver(Kit.s1, text: "run the tests")])
        world = reduce(world, Kit.event(.commandEnded(.deliver(Kit.s1, text: "run the tests"), .held), at: 3, provider: Kit.halo, id: "c1")).0
        XCTAssertEqual(world.sends[EventID("send1")]?.state, "held")
        let turn = TurnStart(summary: "run the tests", hash: Chat.hash("run the tests"))
        world = reduce(world, Kit.event(.turnStarted(turn), at: 4, id: "t1")).0
        XCTAssertEqual(world.sends[EventID("send1")]?.state, "delivered")
    }

    func test_setupStepStartsOnItsFirstSwitchAndApplies() {
        var world = live()
        world = reduce(world, Kit.intent(.set(Setting(key: Setup.key(Kit.claude, "hooks"), value: .bool(true))))).0
        XCTAssertEqual(world.setup["claude-code/hooks"], "applying")
        world = reduce(world, Kit.event(.lifecycle(.setupApplied(step: "hooks")), core, at: 1, id: "s1")).0
        XCTAssertEqual(world.setup["claude-code/hooks"], "applied")
        XCTAssertEqual(world.core, "live")
    }

    func test_R12_caughtUpPublishesTheWholeWorld() {
        var world = World(at: Kit.t0)
        for (n, kind) in [EventKind.lifecycle(.launched), .lifecycle(.loaded)].enumerated() {
            world = reduce(world, Kit.event(kind, core, provider: Kit.halo, id: "l\(n)")).0
        }
        world = reduce(world, appear(Kit.s1, hints: NameHints(title: "web-perf"))).0
        let (next, effects) = reduce(world, Kit.event(.lifecycle(.caughtUp), core, at: 2, provider: Kit.halo, id: "l9"))
        XCTAssertEqual(next.core, "live")
        XCTAssertEqual(effects.patches.first?.nodes.map(\.id), [Kit.s1])
    }

    func test_eventThatChangesNothingStillPersistsAndPublishesItsTime() {
        let event = Kit.event(.unknown(name: "BogusEvent", payload: Data()), id: "u1")
        let (world, effects) = reduce(live(), event)
        XCTAssertEqual(world.at, event.at)
        XCTAssertEqual(effects, [.persist(event), .publish(WorldPatch(at: event.at))])
    }
}

/// Contract C-1: the new readings, the setup listing, edge beats and the patch homes.
final class ContractC1Tests: XCTestCase {
    let core = NodeID("halo/core")

    func live() -> World { Kit.live() }

    func session(_ world: World, _ hints: NameHints = NameHints(prompt: "cut LCP")) -> World {
        reduce(world, Kit.event(.appeared(NodeSeed(kind: .session, project: Kit.lantern, hints: hints)), id: "a1")).0
    }

    func test_namerFollowsDecisionNineNine() {
        var world = session(live())
        let steps: [(Reading, String)] = [
            (.title("Fix the LCP budget"), "Fix the LCP budget"),
            (.agentName("lcp-budget"), "lcp-budget"),
            (.title("Another generated title"), "lcp-budget"),
            (.name("perf"), "perf"),
            (.agentName("lcp-v2"), "perf"),
        ]
        for (n, (reading, name)) in steps.enumerated() {
            world = reduce(world, Kit.event(.measured(reading), at: Double(n), id: "m\(n)")).0
            XCTAssertEqual(world.nodes[Kit.s1]?.name, name, "\(reading)")
        }
    }

    func test_R15_pidAndTerminalLandInFactsAndFocusTheTab() {
        var world = session(live())
        let tab = TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004")
        world = reduce(world, Kit.event(.measured(.pid(40112)), id: "m1")).0
        world = reduce(world, Kit.event(.measured(.terminal(tab)), id: "m2")).0
        XCTAssertEqual(world.nodes[Kit.s1]?.facts.pid, 40112)
        XCTAssertEqual(world.nodes[Kit.s1]?.facts.terminal, tab)
        let (_, effects) = reduce(world, Kit.intent(.focusTerminal(Kit.s1)))
        XCTAssertEqual(effects.last, .focus(tab))
        XCTAssertEqual(reduce(live(), Kit.intent(.focusTerminal(Kit.s1))).1.count, 2, "no tab known: no focus")
    }

    func test_writeCallLinesAddUpOnTheArtifact() {
        var world = reduce(session(live()), Kit.event(.turnStarted(TurnStart(summary: "go")), at: 1, id: "t")).0
        let path = "/Users/dev/code/lantern/docs/plan.md"
        for (n, lines) in [LineChange(added: 120, removed: 0), LineChange(added: 8, removed: 3)].enumerated() {
            let call = Kit.call("w\(n)", "Edit", .write, path, paths: [path], lines: lines)
            world = reduce(world, Kit.event(.toolStarted(call), at: Double(2 + n), id: "s\(n)")).0
            world = reduce(world, Kit.event(.toolEnded(call.id, .ok("done")), at: Double(2 + n), id: "e\(n)")).0
        }
        XCTAssertEqual(world.nodes[NodeID("claude-code/artifact/\(path)")]?.facts.lines, LineChange(added: 128, removed: 3))
    }

    func test_launchStartsASetupChartForEachListedStep() {
        var world = World(at: Kit.t0)
        world = reduce(world, Kit.event(.lifecycle(.launched), core, provider: Kit.halo, id: "l1")).0
        for step in ["hooks", "statusLine"] {
            world = reduce(world, Kit.event(.lifecycle(.setupListed(step: step)), core, id: "l-\(step)")).0
        }
        XCTAssertEqual(world.core, "booting.loading")
        XCTAssertEqual(world.setup, ["claude-code/hooks": "missing", "claude-code/statusLine": "missing"])
    }

    func test_edgeBeatsKeepTheNewestSixtyFourWithinTheHour() throws {
        var world = session(live())
        world = reduce(world, Kit.event(.appeared(NodeSeed(kind: .session, project: Kit.lantern)), Kit.s2, id: "a2")).0
        let line = EdgeID(from: Kit.s1, to: Kit.s2, kind: .becomes)
        for n in 0..<70 { world = reduce(world, Kit.event(.linked(to: Kit.s2, .becomes, note: "resumed"), at: Double(n * 10), id: "b\(n)")).0 }
        let edge = try XCTUnwrap(world.edges[line])
        XCTAssertEqual(edge.volume, 64)
        XCTAssertEqual(edge.beats.count, 64)
        XCTAssertEqual(edge.beats.first, Kit.at(60))
        world = reduce(world, Kit.event(.measured(.cost(1)), at: 3600 + 300, id: "late")).0
        XCTAssertEqual(world.edges[line]?.volume, 39, "the beats older than an hour left")
        XCTAssertEqual(world.edges[line]?.beats.first, Kit.at(310))
    }

    func test_patchCarriesOnlyWhatChangedInTheNewHomes() throws {
        var world = World(at: Kit.t0)
        var effects: [Effect]
        (world, effects) = reduce(world, Kit.event(.lifecycle(.launched), core, provider: Kit.halo, id: "l1"))
        XCTAssertEqual(effects.patches.first?.core, "booting.loading")
        world = session(world)
        (world, effects) = reduce(world, Kit.intent(.mute(.node(Kit.s1), true), id: "i1"))
        XCTAssertEqual(effects.patches.first?.muted, [.node(Kit.s1)])
        XCTAssertNil(effects.patches.first?.core)
        (world, effects) = reduce(world, Kit.intent(.set(Setting(key: Setup.key(Kit.claude, "hooks"), value: .bool(true))), id: "i2"))
        let patch = try XCTUnwrap(effects.patches.first)
        XCTAssertEqual(patch.settings, ["setup.claude-code/hooks": .bool(true)])
        XCTAssertEqual(patch.setup, ["claude-code/hooks": "applying"])
        XCTAssertNil(patch.muted)
        (world, effects) = reduce(world, Kit.event(.lifecycle(.setupFailed(step: "hooks", reason: "read-only")), core, id: "f1"))
        XCTAssertEqual(effects.patches.first?.setupReasons, ["claude-code/hooks": "read-only"])
        (world, effects) = reduce(world, Kit.intent(.send(Kit.s1, text: "hi", mentions: []), id: "send1"))
        XCTAssertEqual(effects.patches.first?.sends.map(\.id), [EventID("send1")])
        XCTAssertEqual(world.sends[EventID("send1")]?.state, "sending")
    }
}
