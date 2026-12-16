#if DEBUG
import AppKit
import Foundation
import HaloKit
import HaloUI
import SwiftUI
import XCTest

@MainActor
final class InspectorPanelTests: XCTestCase {
    func test_R5_everyKindHasItsSummaryAndTabs() throws {
        let world = try PreviewHub.fixture("busy").fixed
        let expected: [(String, [InspectorTab], [String])] = [
            ("web-perf", [.chat, .activity, .files, .processes, .usage], ["Model", "Folder", "Branch", "Context", "Tasks", "Lines", "Cost"]),
            ("bundle-scan", [.transcript, .activity], ["Type", "Owner", "Context", "Tokens"]),
            ("next dev", [.overview, .activity], ["Command", "Folder", "PID", "Ports", "Since"]),
            ("linear", [.tools, .calls], ["Server", "Callers", "Calls", "Failures"]),
            ("tech-spec.md", [.preview, .changes, .activity], ["Path", "Type", "Size", "Writers"]),
        ]
        for (name, tabs, labels) in expected {
            let page = try XCTUnwrap(InspectorPage.build(try world.id(name), in: world, fileSize: { _ in 4_200 }))
            XCTAssertEqual(page.tabs, tabs, name)
            XCTAssertEqual(page.summary.map(\.label), labels, name)
            XCTAssertEqual(page.hasComposer, tabs.contains(.chat), name)
        }
    }

    func test_R5_headerShowsBreadcrumbNameAndStatus() throws {
        let world = try PreviewHub.fixture("busy").fixed
        let artifact = try XCTUnwrap(InspectorPage.build(try world.id("tech-spec.md"), in: world, fileSize: { _ in 4_200 }))
        XCTAssertEqual(artifact.crumbs.map(\.title), ["halo", "halo-core", "tech-spec.md"])
        XCTAssertEqual(artifact.crumbs[1].node, try world.id("halo-core"))
        XCTAssertEqual(artifact.status, "Markdown · 4 KB · written by halo-core 20m ago")
        XCTAssertEqual(artifact.actions.map(\.title), ["Reveal in Finder", "Reference in chat", "Open"])
        XCTAssertEqual(artifact.primary, .open("/Users/dev/code/halo/docs/tech-spec.md"))
        XCTAssertEqual(artifact.usedBy.map(\.title), ["halo-core · wrote"])

        let session = try XCTUnwrap(InspectorPage.build(try world.id("web-perf"), in: world))
        XCTAssertEqual(session.crumbs.map(\.title), ["lantern", "web-perf"])
        XCTAssertEqual(session.status, "Thinking · 4m")
        XCTAssertEqual(session.summary.first { $0.label == "Context" }?.meter, 0.62)
        XCTAssertFalse(session.actions.contains { $0.title.contains("Interrupt") })

        let process = try XCTUnwrap(InspectorPage.build(try world.id("next dev"), in: world))
        XCTAssertEqual(process.usedBy.map(\.title), ["web-perf · owns"])
        XCTAssertTrue(process.actions.contains(.openURL(try XCTUnwrap(URL(string: "http://localhost:3000")))))
    }

    func test_R5_panelOpensAt420AndResizesFrom360To640() throws {
        let controller = InspectorController(hub: try RecordingHub.busy(), world: try PreviewHub.fixture("busy").fixed)
        XCTAssertEqual(controller.width, 420)
        controller.resize(to: 200)
        XCTAssertEqual(controller.width, 360)
        controller.resize(to: 900)
        XCTAssertEqual(controller.width, 640)
        controller.resize(to: 500)
        XCTAssertEqual(controller.width, 500)
    }

    func test_R5_panelDrawsEveryKind() throws {
        let hub = try RecordingHub.busy()
        let controller = InspectorController(hub: hub, world: hub.fixed, fileSize: { _ in 4_200 })
        for name in ["web-perf", "bundle-scan", "next dev", "linear", "tech-spec.md", "blog-draft"] {
            controller.open(try hub.fixed.id(name))
            let host = NSHostingView(rootView: InspectorPanel(controller: controller) { _ in Text("cards") }.frame(height: 800))
            host.frame = NSRect(x: 0, y: 0, width: 700, height: 800)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(host.fittingSize.width, InspectorMetrics.width, name)
            XCTAssertLessThanOrEqual(host.fittingSize.width, InspectorMetrics.width + InspectorMetrics.resizeHandle, name)
        }
        controller.close()
        let closed = NSHostingView(rootView: InspectorPanel(controller: controller))
        XCTAssertEqual(closed.fittingSize.width, 0)
    }

    func test_R5_backAndForwardWalkTheInspectedNodes() throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let controller = InspectorController(hub: hub, world: world)
        let (a, b, c) = (try world.id("web-perf"), try world.id("halo-core"), try world.id("linear"))
        controller.open(a)
        controller.open(b)
        controller.open(c)
        controller.goBack()
        XCTAssertEqual(controller.current, b)
        controller.goBack()
        XCTAssertEqual(controller.current, a)
        XCTAssertFalse(controller.navigation.canGoBack)
        controller.goForward()
        XCTAssertEqual(controller.current, b)
        controller.open(a)
        XCTAssertFalse(controller.navigation.canGoForward)
        XCTAssertEqual(controller.navigation.history, [a, b, a])

        controller.select(.usage)
        controller.open(b)
        controller.goBack()
        XCTAssertEqual(controller.tab, .usage)
    }

    func test_R5_chatReadsTheTranscriptOldestFirstAndPagesBack() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let rows = (0..<60).map { row("r\($0)", $0 % 2 == 0 ? .user : .assistant, "line \($0)", minute: $0) }
        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.open(halo)
        await controller.settle()
        XCTAssertEqual(controller.transcripts[halo]?.map(\.id), rows.suffix(50).map(\.id))
        controller.loadOlder(halo)
        await controller.settle()
        XCTAssertEqual(controller.transcripts[halo]?.map(\.id), rows.map(\.id))

        var patch = WorldPatch(at: hub.fixed.at)
        patch.nodes = [try XCTUnwrap(hub.fixed.nodes[halo])]
        let newer = rows + [row("r60", .assistant, "**done**", minute: 60)]
        hub.transcript(halo, rows: newer)
        controller.apply(patch)
        await controller.settle()
        XCTAssertEqual(controller.transcripts[halo]?.map(\.id), newer.map(\.id))
    }

    func test_R5_activityGroupsToolCallsByTurnNewestFirst() async throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let halo = try world.id("halo-core")
        let start = world.at.addingTimeInterval(-600)
        func event(_ id: String, _ seconds: Double, _ kind: EventKind) -> Event {
            Event(id: EventID(id), at: start.addingTimeInterval(seconds), provider: ProviderID("claude-code"), subject: halo, kind: kind)
        }
        let build = ToolCall(id: ToolCallID("t1"), tool: "Bash", verb: .run, summary: "swift build")
        let edit = ToolCall(id: ToolCallID("t2"), tool: "Edit", verb: .write, summary: "Sources/Ring.swift", paths: ["/Users/dev/code/halo/Sources/Ring.swift"])
        hub.store([
            event("e1", 0, .turnStarted(TurnStart(summary: "build the gauge"))),
            event("e2", 1, .toolStarted(build)),
            event("e3", 4, .toolEnded(build.id, .failed("exit 1"))),
            event("e4", 10, .turnStarted(TurnStart(summary: "fix the ring"))),
            event("e5", 11, .toolStarted(edit)),
            event("e6", 12, .toolEnded(edit.id, .ok("1 file"))),
        ])
        let controller = InspectorController(hub: hub, world: world)
        controller.open(halo, tab: .activity)
        await controller.settle()
        let turns = ActivityLog.turns(controller.events[halo] ?? [])
        XCTAssertEqual(turns.map(\.summary), ["fix the ring", "build the gauge"])
        XCTAssertEqual(turns[1].calls.first?.duration, 3)
        XCTAssertTrue(turns[1].calls.first?.failed == true)
        XCTAssertEqual(ActivityLog.files(controller.events[halo] ?? []).map(\.path), ["/Users/dev/code/halo/Sources/Ring.swift"])
    }

    func test_R5_renameAndFooterActionsSendIntents() async throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let halo = try world.id("halo-core")
        var revealed: [String] = []
        let system = InspectorSystem(reveal: { revealed.append($0) }, open: { _ in }, openURL: { _ in })
        let controller = InspectorController(hub: hub, world: world, system: system)
        controller.open(halo)
        controller.rename("gauge-core")
        controller.perform(.focusTerminal(halo))
        await controller.settle()
        XCTAssertEqual(hub.intents, [.rename(halo, "gauge-core"), .focusTerminal(halo)])

        controller.open(try world.id("tech-spec.md"))
        controller.perform(.revealInFinder("/Users/dev/code/halo/docs/tech-spec.md"))
        XCTAssertEqual(revealed, ["/Users/dev/code/halo/docs/tech-spec.md"])
        controller.perform(.referenceInChat(try world.id("tech-spec.md")))
        XCTAssertEqual(controller.current, halo)
        XCTAssertEqual(controller.tab, .chat)
        XCTAssertEqual(controller.composer(of: halo).text, "/Users/dev/code/halo/docs/tech-spec.md ")
    }
}
#endif
