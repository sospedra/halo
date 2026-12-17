#if DEBUG
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// Round 1, the gaps: a hidden session on no count and in no search, an end that Halo refuses, and a session
/// whose process Halo does not know.
@MainActor final class SessionGapTests: XCTestCase {
    let a = NodeID("claude-code/session/a")
    let b = NodeID("claude-code/session/b")
    let c = NodeID("claude-code/session/c")
    let meridian = ProjectID("/Users/dev/code/meridian")

    func started() -> ReducedCore {
        let core = ReducedCore()
        core.launch()
        return core
    }

    /// web-perf asks a question, auth is idle, and docs works in another project.
    func busy() -> ReducedCore {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.session(c, "docs", pid: 500, project: meridian.raw)
        let question = ToolCall(id: ToolCallID("q1"), tool: "AskUserQuestion", verb: .other, summary: "Which branch?")
        core.feed(.turnStarted(TurnStart(summary: "go")), about: a)
        core.feed(.blocked(.question(question)), about: a)
        core.feed(.turnStarted(TurnStart(summary: "write")), about: c)
        return core
    }

    func found(_ query: String, _ core: ReducedCore) -> [NodeID] {
        PaletteModel.search(query, in: core.model.world).compactMap { item in
            if case .node(let id, _, _) = item { id } else { nil }
        }
    }

    func projects(_ core: ReducedCore) -> [PaletteItem] { PaletteModel.projects("", in: core.model.world) }

    // MARK: - Hidden everywhere

    func test_hiddenSessionIsAbsentFromCountsAndSearch() {
        let core = busy()
        var facts = core.model.facts
        XCTAssertEqual([facts.waiting, facts.needsYou, facts.working, facts.idle], [1, 1, 1, 1])
        XCTAssertEqual(Set(facts.liveSessions), [a, b, c])
        XCTAssertEqual(Set(found("", core)), [a, b, c])
        XCTAssertEqual(found("web-perf", core), [a])
        XCTAssertEqual(projects(core).count, 2)
        XCTAssertEqual(Asks.waits(core.model.world, ShellLooks()).map(\.node), [a], "the question shows as a card")

        core.send(.hide(.node(a), true))
        facts = core.model.facts
        XCTAssertEqual(facts.waiting, 0, "the Dock badge and the menu bar count skip a hidden session that needs you")
        XCTAssertEqual([facts.needsYou, facts.working, facts.idle], [0, 1, 1], "the status capsule skips it too")
        XCTAssertEqual(Set(facts.liveSessions), [b, c])
        XCTAssertEqual(Set(found("", core)), [b, c], "the search lists no hidden session")
        XCTAssertEqual(found("web-perf", core), [], "and finds none by name")
        XCTAssertEqual(found("lantern", core), [b], "nor by project")
        XCTAssertEqual(Asks.waits(core.model.world, ShellLooks()).map(\.node), [], "its question waits on no card and no menu bar row")

        core.send(.hide(.project(meridian), true))
        facts = core.model.facts
        XCTAssertEqual([facts.waiting, facts.needsYou, facts.working, facts.idle], [0, 0, 0, 1], "a hidden project counts nowhere")
        XCTAssertEqual(facts.liveSessions, [b])
        XCTAssertEqual(found("docs", core), [])
        XCTAssertEqual(found("meridian", core), [])
        XCTAssertEqual(projects(core), [.project(ProjectID("/Users/dev/code/lantern"), title: "lantern")], "the project filter skips it")

        core.send(.hide(.node(a), false))
        core.send(.hide(.project(meridian), false))
        facts = core.model.facts
        XCTAssertEqual([facts.waiting, facts.needsYou, facts.working, facts.idle], [1, 1, 1, 1], "Unhide brings each count back")
        XCTAssertEqual(Set(found("", core)), [a, b, c])
    }

    // MARK: - An end that Halo refuses

    func endAction(of id: NodeID, in world: World) throws -> SessionAction {
        let node = try XCTUnwrap(world.nodes[id])
        return try XCTUnwrap(SessionMenu.actions(for: node, in: world).first { $0.intent == .end(id) })
    }

    func ends(on hub: RecordingHub) -> SessionEnds { SessionEnds(hub: hub, surface: SurfaceID("window")) }

    func test_refusedEndTellsThePersonWhy() async throws {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth")
        let world = core.model.world
        let hub = RecordingHub(world)
        let ends = ends(on: hub)
        var shown = 0
        ends.onNotice = { shown += 1 }

        await ends.run(try endAction(of: a, in: world), in: world)
        XCTAssertEqual(hub.intents, [.end(a)])
        XCTAssertEqual(ends.notices, [], "an end that Halo takes says nothing")
        XCTAssertEqual(shown, 0)

        ends.stillRuns([ProcessMark(pid: 100, seen: world.at, isAgent: true), ProcessMark(pid: 222, seen: world.at)], in: world)
        XCTAssertEqual(ends.notices.map(\.text), ["Halo could not end web-perf. One of its processes still runs."])

        hub.answer = .refused("Halo is not running")
        await ends.run(try endAction(of: a, in: world), in: world)
        XCTAssertEqual(ends.notices.last?.text, "Halo could not end web-perf. Halo is not running.")
        await ends.run(SessionMenu.stopAll(world), in: world)
        XCTAssertEqual(ends.notices.last?.text, "Halo could not stop the sessions. Halo is not running.")
        XCTAssertEqual(ends.notices.count, 3, "one notice per refusal")
        XCTAssertEqual(shown, 3, "each notice asks the app to show the window")

        let size = CGSize(width: 900, height: 300)
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        let screen = ScreenAudit("end-notices", backdrop: Backdrop(size: size, sky: sky), content: SessionNotices(ends: ends))
        let lines = screen.elements.filter { $0.role == "AXStaticText" }.map(\.name)
        XCTAssertEqual(lines, ends.notices.map(\.text), "the window shows each reason")
        let dismiss = try XCTUnwrap(screen.elements.first { $0.role == "AXButton" && $0.name == "Dismiss" })
        XCTAssertTrue(dismiss.press())
        XCTAssertEqual(ends.notices.count, 2, "Dismiss takes the notice away")
    }

    func test_stopAllSaysWhichSessionsItLeft() async throws {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth")
        core.session(c, "docs")
        let world = core.model.world
        let hub = RecordingHub(world)
        let ends = ends(on: hub)

        await ends.run(SessionMenu.stopAll(world), in: world)
        XCTAssertEqual(hub.intents, [.park], "the session with a known process still stops")
        XCTAssertEqual(ends.notices.map(\.text), ["Halo left 2 sessions running. It does not know their processes."])

        ends.stillRuns([ProcessMark(pid: 999, seen: world.at, isAgent: true)], in: world)
        XCTAssertEqual(ends.notices.last?.text, "Halo could not end a session. One of its processes still runs.")
    }

    // MARK: - A session with no known process

    func test_sessionWithNoProcessCannotBeEnded() async throws {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth")
        core.session(c, "docs", pid: 500)
        core.feed(.vanished, about: c)
        var world = core.model.world

        let known = try endAction(of: a, in: world)
        XCTAssertTrue(known.isEnabled)
        XCTAssertNil(known.reason)
        let unknown = try endAction(of: b, in: world)
        XCTAssertFalse(unknown.isEnabled, "End session shows, and is off")
        XCTAssertEqual(unknown.reason, "Halo does not know the process of this session")
        let resting = try endAction(of: c, in: world)
        XCTAssertFalse(resting.isEnabled)
        XCTAssertEqual(resting.reason, "This session is not running")

        let hub = RecordingHub(world)
        let ends = ends(on: hub)
        await ends.run(unknown, in: world)
        XCTAssertEqual(hub.intents, [], "an item that is off sends nothing")
        XCTAssertEqual(ends.notices.map(\.text), ["Halo does not know the process of this session."])

        core.send(.end(b))
        XCTAssertEqual(core.commands, [], "the core ends no session whose process it does not know")
        XCTAssertTrue(core.model.world.liveSessions.contains(b), "so the session runs on")

        core.send(.end(a))
        XCTAssertEqual(core.commands.count, 1, "a session with a known process ends")
        core.feed(.vanished, about: a)
        world = core.model.world
        let stop = SessionMenu.stopAll(world)
        XCTAssertFalse(stop.isEnabled, "Stop all sessions has no session it can stop")
        XCTAssertEqual(stop.reason, "Halo does not know the process of any running session")
        XCTAssertEqual(SessionMenu.stopAll(World(at: .distantPast)).reason, "No session is running")
    }
}
#endif
