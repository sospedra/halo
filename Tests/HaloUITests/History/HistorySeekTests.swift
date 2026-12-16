import Foundation
import HaloKit
import HaloUI
import XCTest

/// R9: the History graph draws `Hub.world(at:)` for the playhead, and a lane opens the inspector at its moment.
@MainActor final class HistorySeekTests: XCTestCase {
    func window() async throws -> HistoryWindow {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        await window.open()
        return window
    }

    func test_R9_aScrubShowsTheWorldAtThePlayheadWithItsMoment() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.history.scrub(to: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        XCTAssertEqual(window.model.ui.time, .paused)
        let shown = try XCTUnwrap(window.history.scene.world.nodes[auth])
        XCTAssertEqual(ChartLooks().look(of: shown), .needsYou)
        XCTAssertEqual(window.history.caption.time, "12:40")
        XCTAssertEqual(window.history.caption.rest, " · Tuesday 15 Dec · as it was")
        XCTAssertEqual(window.history.rows.first?.title, "auth-statechart needs you")
    }

    func test_R9_aClickOnARowMovesThePlayheadToIt() async throws {
        let window = try await window()
        window.history.choose(filter: .errors)
        let row = try XCTUnwrap(window.history.rows.last)
        window.history.scrub(to: row.at)
        await window.history.settle()
        XCTAssertEqual(window.history.playhead, row.at)
        XCTAssertEqual(window.history.rows.first, row)
    }

    func test_R9_aLaneClickOpensTheInspectorWithTheTranscriptAtThatMoment() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.hub.transcript(auth, rows: [
            TranscriptItem(id: "a", at: HistoryWindow.at("12:00:00"), role: .user, text: "add the guard"),
            TranscriptItem(id: "b", at: HistoryWindow.at("12:40:00"), role: .assistant, text: "pushing the branch"),
            TranscriptItem(id: "c", at: HistoryWindow.at("13:00:00"), role: .assistant, text: "the push went through"),
        ])
        window.history.inspect(auth, at: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        let inspector = try XCTUnwrap(window.history.replayInspector)
        XCTAssertEqual(inspector.current, auth)
        XCTAssertEqual(inspector.world.at, HistoryWindow.at("12:40:30"))
        XCTAssertEqual(inspector.transcripts[auth]?.map(\.id), ["a", "b"])
    }

    func test_R9_theReplayInspectorSendsNothing() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.history.inspect(auth, at: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        let inspector = try XCTUnwrap(window.history.replayInspector)
        inspector.send(.send(auth, text: "try again", mentions: []))
        await inspector.settle()
        XCTAssertEqual(inspector.notice, MomentHub.refusal)
        XCTAssertTrue(window.hub.intents.isEmpty)
    }

    func test_R9_replayHidesTheLiveSurfacesAndLiveShowsThemAgain() async throws {
        let window = try await window()
        XCTAssertFalse(window.history.isReplay)
        window.history.scrub(to: HistoryWindow.at("10:00:00"))
        await window.history.settle()
        XCTAssertTrue(window.history.isReplay, "cards, the composer and the live inspector hide")
        window.press(UIKeys.live)
        XCTAssertFalse(window.history.isReplay)
        XCTAssertNil(window.history.replayInspector)
    }

    func test_R9_theLiveHistoryGraphFollowsPatches() async throws {
        let window = try await window()
        var patch = WorldPatch(at: HistoryWindow.at("14:49:00"))
        var node = try XCTUnwrap(window.model.world.nodes.values.first { $0.kind == .session })
        node.name = "renamed"
        patch.nodes = [node]
        window.model.apply(patch)
        window.history.react(to: patch)
        XCTAssertEqual(window.history.scene.world.nodes[node.id]?.name, "renamed")
    }
}
