import Foundation
import HaloKit
import HaloUI
import SwiftUI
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

    /// In replay the inspector's Chat tab shows the transcript with no composer, and History's toolbar
    /// shows no usage capsule, because its timeline shows usage. The live inspector and Graph show both.
    func test_replayHidesComposerAndUsageCapsule() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.history.inspect(auth, at: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        let replay = try XCTUnwrap(window.history.replayInspector)
        replay.select(.chat)
        replay.setComposing(true)
        XCTAssertFalse(replay.composing)
        let live = InspectorController(hub: window.hub, world: window.hub.live)
        live.open(auth, tab: .chat)
        XCTAssertFalse(Self.screen("replay", InspectorPanel(controller: replay)).contains { $0.name.hasPrefix("Message to") })
        XCTAssertTrue(Self.screen("live", InspectorPanel(controller: live)).contains { $0.name.hasPrefix("Message to") })

        let counts = try XCTUnwrap(UsageSummary.make(window.model.world, now: Date()).counts)
        XCTAssertTrue(window.model.ui.isHistory)
        XCTAssertFalse(Self.screen("history", Toolbar(model: window.model) { _ in }).contains { $0.name.contains(counts) })
        window.press(UIKeys.graph)
        XCTAssertTrue(Self.screen("graph", Toolbar(model: window.model) { _ in }).contains { $0.name.contains(counts) })
    }

    /// Every element a view shows to VoiceOver, in a window the size of History.
    private static func screen(_ name: String, _ content: some View) -> [AXItem] {
        let sky = DisplayTests.render(Tokens.Sky.base.color, size: HistoryWindow.size)
        return sky.map { ScreenAudit(name, backdrop: Backdrop(size: HistoryWindow.size, sky: $0), content: content).elements } ?? []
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
