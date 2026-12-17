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

        core.send(.hide(.node(a), true))
        facts = core.model.facts
        XCTAssertEqual(facts.waiting, 0, "the Dock badge and the menu bar count skip a hidden session that needs you")
        XCTAssertEqual([facts.needsYou, facts.working, facts.idle], [0, 1, 1], "the status capsule skips it too")
        XCTAssertEqual(Set(facts.liveSessions), [b, c])
        XCTAssertEqual(Set(found("", core)), [b, c], "the search lists no hidden session")
        XCTAssertEqual(found("web-perf", core), [], "and finds none by name")
        XCTAssertEqual(found("lantern", core), [b], "nor by project")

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
}
