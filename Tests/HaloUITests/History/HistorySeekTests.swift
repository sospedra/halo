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
        let inspector = try XCTUnwrap(window.history.shownInspector)
        XCTAssertEqual(inspector.current, auth)
        XCTAssertEqual(inspector.world.at, HistoryWindow.at("12:40:30"))
        XCTAssertEqual(inspector.transcripts[auth]?.map(\.id), ["a", "b"])
    }

    func test_R9_theReplayInspectorSendsNothing() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.history.inspect(auth, at: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        let inspector = try XCTUnwrap(window.history.shownInspector)
        inspector.send(.send(auth, text: "try again", mentions: []))
        await inspector.settle()
        XCTAssertEqual(inspector.notice, MomentHub.refusal)
        XCTAssertTrue(window.hub.intents.isEmpty)
    }

    func test_R9_aReplayShowsTheGraphAsItWasAndNowShowsTheOldSessionsAgain() async throws {
        let window = try await window()
        XCTAssertFalse(window.history.isReplay)
        XCTAssertEqual(window.history.stage, .sessions)
        window.history.scrub(to: HistoryWindow.at("10:00:00"))
        await window.history.settle()
        XCTAssertTrue(window.history.isReplay)
        XCTAssertEqual(window.history.stage, .replay)
        XCTAssertFalse(window.history.scene.rests, "the graph as it was draws")
        window.press(UIKeys.live)
        XCTAssertFalse(window.history.isReplay)
        XCTAssertEqual(window.history.stage, .sessions)
        XCTAssertNil(window.history.shownInspector)
    }

    /// In replay the inspector's Chat tab shows the transcript with no composer, and History's toolbar
    /// shows no usage capsule, because its timeline shows usage. The live inspector and Graph show both.
    func test_replayHidesComposerAndUsageCapsule() async throws {
        let window = try await window()
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        window.history.inspect(auth, at: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        let replay = try XCTUnwrap(window.history.shownInspector)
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

    func test_R9_theTimelineFollowsLivePatchesAndTheGraphOfHistoryDoesNot() async throws {
        let window = try await window()
        var patch = WorldPatch(at: HistoryWindow.at("14:49:00"))
        var node = try XCTUnwrap(window.model.world.nodes.values.first { $0.kind == .session })
        node.name = "renamed"
        patch.nodes = [node]
        window.feed(patch)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:50:00"), "the playhead stays at now")
        XCTAssertTrue(window.history.scene.world.nodes.isEmpty)
    }
}

/// History is a screen of its own (feedback round 1): it never shows the live graph, it lists the old sessions,
/// and the graph comes back as it was.
@MainActor final class HistoryScreenTests: XCTestCase {
    private func renamed(_ window: HistoryWindow, _ id: NodeID, at time: String) throws -> WorldPatch {
        var patch = WorldPatch(at: HistoryWindow.at(time))
        var node = try XCTUnwrap(window.model.world.nodes[id])
        node.name = "renamed"
        patch.nodes = [node]
        return patch
    }

    /// The names of the controls and texts a view shows to VoiceOver, in a window the size of History.
    private func names(_ content: some View) throws -> [String] {
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: HistoryWindow.size))
        return ScreenAudit("history", backdrop: Backdrop(size: HistoryWindow.size, sky: sky), content: content).elements.map(\.name)
    }

    func test_historyScreenDrawsNoLiveGraph() async throws {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        let view = GraphSKView(frame: CGRect(origin: .zero, size: HistoryWindow.size))
        view.host(window.scene)
        XCTAssertTrue(window.scene.gate.isOpen)
        XCTAssertFalse(view.isPaused, "the graph screen draws the live graph")

        await window.open()
        XCTAssertFalse(window.scene.gate.isOpen, "the live graph asks for no frames while History shows")
        XCTAssertTrue(view.isPaused)
        XCTAssertEqual(window.history.stage, .sessions)
        XCTAssertTrue(window.history.scene.world.nodes.isEmpty, "History holds no live node")
        XCTAssertTrue(window.history.scene.marks().isEmpty, "History draws no node at now")
        XCTAssertFalse(window.history.scene.gate.isOpen, "the empty graph of History asks for no frames either")

        window.feed(try renamed(window, auth, at: "14:49:00"))
        window.scene.focused = auth
        XCTAssertFalse(window.scene.gate.isOpen, "a live patch asks for no frame")
        XCTAssertTrue(view.isPaused)
        XCTAssertEqual(window.scene.world.nodes[auth]?.name, "renamed", "the resting graph keeps the World")
        XCTAssertTrue(window.history.scene.world.nodes.isEmpty)
        XCTAssertTrue(window.history.scene.marks().isEmpty)

        window.history.scrub(to: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        XCTAssertEqual(window.history.stage, .replay)
        XCTAssertEqual(window.history.scene.world.at, HistoryWindow.at("12:40:30"), "a replay draws the past, not the live World")
        XCTAssertFalse(window.scene.gate.isOpen, "the live graph rests through a replay")
        XCTAssertTrue(view.isPaused)
    }

    func test_historyListsOldSessionsWithResume() async throws {
        let draft = try XCTUnwrap(OldSession.list(try ArchiveHub.busyDay().live, looks: ShellLooks()).first, "the busy day has one old session")
        let window = HistoryWindow(hub: try HistoryPicture.eveningHub())
        let web = try XCTUnwrap(window.node(named: "web-perf"))
        let core = try XCTUnwrap(window.node(named: "halo-core"))
        await window.open()

        XCTAssertEqual(window.history.sessions.map(\.name), ["halo-core", "web-perf", draft.name], "newest first")
        XCTAssertEqual(window.history.sessions.map(\.project), ["halo", "lantern", draft.project])
        let shown = try names(HistoryChrome(history: window.history))
        XCTAssertEqual(shown.filter { $0 == "Resume" }.count, 3, "each old session has Resume")
        XCTAssertEqual(shown.filter { $0 == "Open transcript" }.count, 3, "each old session has Open transcript")
        XCTAssertTrue(shown.contains("3 sessions that stopped, newest first"))

        window.history.resume(core)
        await window.history.settle()
        XCTAssertEqual(window.hub.intents, [.resume(core, prompt: nil)])
        XCTAssertEqual(window.history.sessions.first?.isResuming, true)

        var patch = WorldPatch(at: HistoryWindow.at("14:50:00"))
        var live = try XCTUnwrap(window.model.world.nodes[core])
        live.state = "live.idle"
        patch.nodes = [live]
        window.feed(patch)
        XCTAssertEqual(window.history.sessions.map(\.name), ["web-perf", draft.name], "a resumed session leaves the list")

        window.hub.refuse("Claude Code is not installed.")
        window.history.resume(web)
        await window.history.settle()
        XCTAssertEqual(window.history.notice, "Claude Code is not installed.")
        XCTAssertEqual(window.history.sessions.first?.isResuming, false)

        window.hub.transcript(web, rows: [
            TranscriptItem(id: "a", at: HistoryWindow.at("09:00:00"), role: .user, text: "cut LCP under 2 s"),
            TranscriptItem(id: "b", at: HistoryWindow.at("14:39:00"), role: .assistant, text: "the hero image loads first now"),
        ])
        window.history.openTranscript(web)
        await window.history.settle()
        let inspector = try XCTUnwrap(window.history.shownInspector)
        XCTAssertEqual(inspector.current, web)
        XCTAssertEqual(inspector.tab, .chat)
        XCTAssertEqual(inspector.transcripts[web]?.map(\.id), ["a", "b"])
    }

    func test_graphReturnsInTheStateItHad() async throws {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        let auth = try XCTUnwrap(window.node(named: "auth-statechart"))
        let web = try XCTUnwrap(window.node(named: "web-perf"))
        window.step(.click(auth))
        window.step(.camera)
        window.scene.move(to: CameraPose(center: CGPoint(x: 120, y: -40), zoom: 0.8), animated: false)
        let pose = window.scene.pose
        XCTAssertEqual(window.model.ui.inspected, auth)
        XCTAssertEqual(window.model.ui.focus, .node(auth))
        XCTAssertEqual(window.model.ui.camera, .free)

        await window.open()
        window.history.scrub(to: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        window.history.inspect(web, at: HistoryWindow.at("13:00:00"))
        await window.history.settle()
        XCTAssertEqual(window.history.shownInspector?.current, web)
        window.press(UIKeys.escape)
        XCTAssertNil(window.history.shownInspector, "esc closes the inspector of History")
        for key in [UIKeys.escape, UIKeys.escape, UIKeys.inspector, UIKeys.needsYou, UIKeys.fit, UIKeys.zoomIn, UIKeys.live] {
            window.press(key)
        }
        window.step(.camera)
        window.feed(try renamed(window, web, at: "14:49:00"))
        XCTAssertEqual(window.model.ui.inspected, auth, "History keys leave the inspector of the graph alone")
        XCTAssertEqual(window.model.ui.focus, .node(auth))
        XCTAssertEqual(window.model.ui.camera, .free)

        window.press(UIKeys.graph)
        XCTAssertFalse(window.model.ui.isHistory)
        XCTAssertEqual(window.model.ui.time, .live)
        XCTAssertEqual(window.model.ui.inspected, auth, "the same inspector")
        XCTAssertEqual(window.model.ui.focus, .node(auth), "the same selection")
        XCTAssertEqual(window.model.ui.camera, .free)
        XCTAssertEqual(window.scene.pose, pose, "the same camera")
        XCTAssertTrue(window.scene.gate.isOpen, "the live graph draws again")
        XCTAssertEqual(window.scene.drawing(of: web)?.name?.runs.map(\.text).joined(), "renamed", "and draws what changed meanwhile")
    }

    func test_aClickOnALiveNodeFromHistoryReturnsToTheGraph() async throws {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        let web = try XCTUnwrap(window.node(named: "web-perf"))
        await window.open()
        window.history.scrub(to: HistoryWindow.at("12:40:30"))
        await window.history.settle()
        window.step(.click(web))
        XCTAssertFalse(window.model.ui.isHistory, "a search result or a notice shows its node on the graph")
        XCTAssertEqual(window.model.ui.time, .live)
        XCTAssertEqual(window.model.ui.inspected, web)
        XCTAssertFalse(window.scene.rests)
    }
}
