import HaloKit
import XCTest

/// Round 1: hide (chart 14), end, park and resume (chart 15), as the reducer runs them.
final class SessionControlTests: XCTestCase {
    let core = NodeID("halo/core")
    let server = NodeID("system/process/200")
    let system = ProviderID("system")

    /// Applies the events in order, with a fresh id and second for each, and returns every effect.
    func play(_ world: World, _ steps: [(EventKind, NodeID)]) -> (World, [Effect]) {
        steps.enumerated().reduce((world, [Effect]())) { result, step in
            let (kind, subject) = step.element
            let isIntent = if case .intent = kind { true } else { false }
            let isLifecycle = if case .lifecycle = kind { true } else { false }
            let provider = isIntent || isLifecycle ? Kit.halo : Kit.claude
            let id = "\(result.0.at.timeIntervalSince(Kit.t0))-\(step.offset)-\(kind.name)"
            let event = Kit.event(kind, subject, at: result.0.at.timeIntervalSince(Kit.t0) + 1, provider: provider, id: id)
            let (next, effects) = reduce(result.0, event)
            return (next, result.1 + effects)
        }
    }

    func intent(_ intent: Intent) -> EventKind { .intent(intent, from: SurfaceID("window")) }

    func seed(_ title: String, _ kind: NodeKind = .session, owner: NodeID? = nil) -> EventKind {
        .appeared(NodeSeed(kind: kind, project: Kit.lantern, owner: owner, hints: NameHints(title: title)))
    }

    /// Two live sessions with their processes known, and one server that s1 started.
    func twoSessions() -> World {
        play(Kit.live(), [
            (seed("web-perf"), Kit.s1), (.measured(.pid(100)), Kit.s1),
            (seed("auth"), Kit.s2), (.measured(.pid(300)), Kit.s2),
            (seed("next dev", .process, owner: Kit.s1), server), (.measured(.pid(200)), server),
        ]).0
    }

    // MARK: - Chart 14

    func test_aHiddenSessionHidesWhatItOwnsAndAHiddenProjectHidesItsNodes() {
        var world = play(twoSessions(), [(intent(.hide(.node(Kit.s1), true)), Kit.s1)]).0
        XCTAssertTrue(world.isHidden(Kit.s1))
        XCTAssertTrue(world.isHidden(server), "a process of a hidden session")
        XCTAssertFalse(world.isHidden(Kit.s2))
        world = play(world, [(intent(.hide(.node(Kit.s1), false)), Kit.s1), (intent(.hide(.project(Kit.lantern), true)), core)]).0
        XCTAssertTrue(world.isHidden(Kit.s1) && world.isHidden(Kit.s2) && world.isHidden(server))
        world = play(world, [(intent(.hide(.project(Kit.lantern), false)), core)]).0
        XCTAssertFalse(world.isHidden(Kit.s1))
        XCTAssertEqual(world.hidden, [:])
    }

    func test_aHiddenSessionThatComesBackIsAnnouncedOnceUntilItRestsAgain() {
        var world = play(twoSessions(), [(.vanished, Kit.s1), (intent(.hide(.node(Kit.s1), true)), Kit.s1)]).0
        XCTAssertEqual(world.hiddenAwake, [], "a hidden session that rests shows no banner")
        world = play(world, [(seed("web-perf"), Kit.s1)]).0
        XCTAssertEqual(world.hiddenAwake, [Kit.s1])
        world = play(world, [(.turnStarted(TurnStart(summary: "go")), Kit.s1), (.turnEnded(.ok), Kit.s1)]).0
        XCTAssertEqual(world.hiddenAwake, [Kit.s1], "one banner while it runs")
        world = play(world, [(.vanished, Kit.s1)]).0
        XCTAssertEqual(world.hiddenAwake, [], "the banner goes with the process")
        XCTAssertTrue(world.isHidden(Kit.s1))
    }

    func test_aSessionHiddenWhileItRunsIsNotAnnounced() {
        let world = play(twoSessions(), [
            (intent(.hide(.node(Kit.s1), true)), Kit.s1), (.turnStarted(TurnStart(summary: "go")), Kit.s1),
        ]).0
        XCTAssertEqual(world.hiddenAwake, [])
    }

    func test_aHiddenProjectAnnouncesNoSession() {
        let world = play(twoSessions(), [
            (.vanished, Kit.s1), (intent(.hide(.project(Kit.lantern), true)), core), (seed("web-perf"), Kit.s1),
        ]).0
        XCTAssertEqual(world.hiddenAwake, [])
        XCTAssertTrue(world.isHidden(Kit.s1))
    }

    func test_aHiddenSessionPostsNoNotice() {
        let failing: [(EventKind, NodeID)] = [(.turnStarted(TurnStart(summary: "go")), Kit.s1), (.turnEnded(.failed("overloaded")), Kit.s1)]
        XCTAssertEqual(play(twoSessions(), failing).1.notices.map(\.kind), [.error])
        let hidden = play(twoSessions(), [(intent(.hide(.node(Kit.s1), true)), Kit.s1)]).0
        XCTAssertEqual(play(hidden, failing).1.notices, [])
        let project = play(twoSessions(), [(intent(.hide(.project(Kit.lantern), true)), core)]).0
        XCTAssertEqual(play(project, failing).1.notices, [])
    }

    func test_aRequestOfAHiddenSessionPassesToTheAgentsOwnDialog() {
        let id = PermissionID("claude-code/permission/p1")
        let ask: [(EventKind, NodeID)] = [
            (.turnStarted(TurnStart(summary: "go")), Kit.s1),
            (.blocked(.permission(PermissionRequest(id: id, call: Kit.call("t1")))), Kit.s1),
        ]
        let shown = play(twoSessions(), ask)
        XCTAssertEqual(shown.0.permissions[id]?.state, "pending")
        XCTAssertEqual(shown.1.notices.count, 1)

        let hidden = play(twoSessions(), [(intent(.hide(.node(Kit.s1), true)), Kit.s1)] + ask)
        XCTAssertEqual(hidden.0.permissions[id]?.state, "passed", "no card and no menu bar row")
        XCTAssertEqual(hidden.1.commands, [.decide(id, .pass)])
        XCTAssertEqual(hidden.1.notices, [])
    }

    // MARK: - End

    func test_endNamesTheSessionsProcessAndTheProcessesItStarted() throws {
        let world = twoSessions()
        let (_, effects) = play(world, [(intent(.end(Kit.s1)), Kit.s1)])
        guard case .command(let provider, .end(let node, let marks))? = effects.first(where: { if case .command = $0 { true } else { false } }) else {
            return XCTFail("no end command in \(effects)")
        }
        XCTAssertEqual(provider, system)
        XCTAssertEqual(node, Kit.s1)
        XCTAssertEqual(marks.map(\.pid), [100, 200], "the session first, then what it started, and nothing of s2")
        XCTAssertEqual(marks.map(\.isAgent), [true, false])
        XCTAssertEqual(marks.first?.seen, world.nodes[Kit.s1]?.since)
    }

    func test_endNeedsALiveSessionWithAKnownProcess() {
        let world = play(twoSessions(), [(seed("no-pid"), NodeID("claude-code/session/s3")), (.vanished, Kit.s2)]).0
        XCTAssertTrue(world.canEnd(Kit.s1))
        XCTAssertFalse(world.canEnd(NodeID("claude-code/session/s3")), "no process known")
        XCTAssertFalse(world.canEnd(Kit.s2), "it rests")
        XCTAssertFalse(world.canEnd(server), "not a session")
        XCTAssertEqual(play(world, [(intent(.end(Kit.s2)), Kit.s2), (intent(.end(server)), server)]).1.commands, [])
    }

    func test_aStoppedSessionRestsAndForgetsItsProcess() {
        let world = twoSessions()
        let marks = [ProcessMark(pid: 100, seen: Kit.t0, isAgent: true)]
        let refused = play(world, [(.commandEnded(.end(Kit.s1, marks), .refused("no")), Kit.s1)]).0
        XCTAssertEqual(refused.nodes[Kit.s1]?.state, "live.idle")
        let done = play(world, [(.commandEnded(.end(Kit.s1, marks), .done), Kit.s1)]).0
        XCTAssertEqual(done.nodes[Kit.s1]?.state, "dormant")
        XCTAssertNil(done.nodes[Kit.s1]?.facts.pid, "another program can take the PID")
        XCTAssertEqual(done.nodes[Kit.s2]?.state, "live.idle")
        XCTAssertEqual(play(done, [(intent(.end(Kit.s1)), Kit.s1)]).1.commands, [], "a stale PID is never signalled")
    }

    // MARK: - Chart 15

    func test_parkEndsEveryLiveSessionAndRemembersIt() {
        let (world, effects) = play(twoSessions(), [(intent(.park), core)])
        let ended = effects.commands.compactMap { command -> NodeID? in
            if case .end(let node, _) = command { node } else { nil }
        }
        XCTAssertEqual(ended, [Kit.s1, Kit.s2])
        XCTAssertEqual(world.parkedSessions, [Kit.s2, Kit.s1], "in name order: auth, web-perf")
    }

    func test_sessionsLiveAtTheLastRunAndGoneAtLaunchAreParked() {
        var world = twoSessions()
        world = play(world, [(.lifecycle(.launched), core), (.lifecycle(.loaded), core)]).0
        XCTAssertEqual(world.parkedSessions, [], "nothing is parked before the first scan tells")
        world = play(world, [(.vanished, Kit.s1), (.lifecycle(.caughtUp), core)]).0
        XCTAssertEqual(world.parkedSessions, [Kit.s1], "s1 died while Halo was off. s2 still runs")
        XCTAssertEqual(world.parked.count, 1)
    }

    func test_aSessionThatDiesWhileHaloRunsIsNotParked() {
        let world = play(twoSessions(), [(.vanished, Kit.s1)]).0
        XCTAssertEqual(world.parked, [:])
    }

    func launch(_ setting: String?, hidden: Bool = false) -> (World, [Effect]) {
        var world = play(twoSessions(), [(intent(.park), core)]).0
        if let setting { world.settings["sessions.resumeAtLaunch"] = .text(setting) }
        if hidden { world = play(world, [(intent(.hide(.node(Kit.s1), true)), Kit.s1)]).0 }
        world = play(world, [(.vanished, Kit.s1), (.vanished, Kit.s2)]).0
        return play(world, [(.lifecycle(.launched), core), (.lifecycle(.loaded), core), (.lifecycle(.caughtUp), core)])
    }

    func test_askKeepsTheParkedSessionsForTheSheet() {
        for setting in [nil, "ask"] {
            let (world, effects) = launch(setting)
            XCTAssertEqual(world.parkedSessions, [Kit.s2, Kit.s1])
            XCTAssertEqual(effects.commands, [])
        }
    }

    func test_alwaysResumesAndNeverForgets() {
        let (always, resumed) = launch("always")
        XCTAssertEqual(resumed.commands, [.resume(Kit.s1, prompt: nil), .resume(Kit.s2, prompt: nil)])
        XCTAssertEqual(always.parked, [:])
        let (never, none) = launch("never")
        XCTAssertEqual(none.commands, [])
        XCTAssertEqual(never.parked, [:])
    }

    func test_alwaysNeverResumesAHiddenSession() {
        let (world, effects) = launch("always", hidden: true)
        XCTAssertEqual(effects.commands, [.resume(Kit.s2, prompt: nil)])
        XCTAssertEqual(world.parked, [:])
    }

    func test_theSheetsAnswerResumesTheTickedSessionsAndForgetsTheRest() {
        let (world, _) = launch("ask")
        let (after, effects) = play(world, [(intent(.resumeParked([Kit.s2])), core)])
        XCTAssertEqual(effects.commands, [.resume(Kit.s2, prompt: nil)])
        XCTAssertEqual(after.parked, [:])
    }

    func test_aParkedSessionThatStillRunsAtTheNextLaunchLeavesTheList() {
        var world = play(twoSessions(), [(intent(.park), core)]).0
        world = play(world, [(.vanished, Kit.s1)]).0
        let (after, effects) = play(world, [(.lifecycle(.launched), core), (.lifecycle(.loaded), core), (.lifecycle(.caughtUp), core)])
        XCTAssertEqual(after.parkedSessions, [Kit.s1], "the end of s2 never came: it still runs, so nothing is there to resume")
        XCTAssertEqual(after.parked.count, 1)
        XCTAssertEqual(effects.commands, [])
    }

    func test_aParkedSessionResumedElsewhereLeavesTheList() {
        let (world, _) = launch("ask")
        let after = play(world, [(seed("web-perf"), Kit.s1)]).0
        XCTAssertEqual(after.parkedSessions, [Kit.s2])
    }

    // MARK: - Patches and coding

    func test_thePatchCarriesTheHiddenAndParkedSetsWhenTheyChange() throws {
        let (world, effects) = play(twoSessions(), [(intent(.hide(.node(Kit.s1), true)), Kit.s1)])
        XCTAssertEqual(effects.patches.last?.hidden, world.hidden)
        XCTAssertNil(effects.patches.last?.parked)
        let parked = play(world, [(intent(.park), core)])
        XCTAssertEqual(parked.1.patches.last?.parked, parked.0.parked)
        XCTAssertNil(parked.1.patches.last?.hidden)
    }

    func test_aWorldAndAPatchFromBeforeThisRoundStillDecode() throws {
        let world = try JSONDecoder().decode(World.self, from: Data(#"{"at": 0}"#.utf8))
        XCTAssertEqual(world.hidden, [:])
        XCTAssertEqual(world.parked, [:])
        let patch = try JSONDecoder().decode(WorldPatch.self, from: Data(#"{"at": 0}"#.utf8))
        XCTAssertNil(patch.hidden)
        XCTAssertNil(patch.parked)
        let (full, _) = play(twoSessions(), [(intent(.hide(.project(Kit.lantern), true)), core), (intent(.park), core)])
        let copy = try JSONDecoder().decode(World.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(copy.hidden, full.hidden)
        XCTAssertEqual(copy.parked, full.parked)
    }
}
