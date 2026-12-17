#if DEBUG
import AppKit
import Foundation
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The inspector panel in a window that is never shown, as the app hosts it.
@MainActor final class ChatWindow {
    let controller: InspectorController
    let host: NSView
    let window: NSWindow

    init(_ controller: InspectorController, size: CGSize = CGSize(width: 440, height: 800)) {
        ScreenAudit.enableAccessibility()
        self.controller = controller
        host = NSHostingView(rootView: InspectorPanel(controller: controller).frame(height: size.height))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        settle()
    }

    /// Lets SwiftUI and the table finish: two turns of the main loop with a layout after each.
    func settle() {
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        host.layoutSubtreeIfNeeded()
    }

    /// The transcript table the Chat tab draws.
    var table: NSTableView? { Self.table(in: host) }

    /// The element VoiceOver reads under this name.
    func element(named name: String) -> AXItem? {
        AXItem(host, path: "chat")?.all.first { $0.name == name }
    }

    /// Where the table puts one row, and what the row's view needs.
    struct Placement {
        let row: Int
        /// The row's slot in the table.
        let slot: CGRect
        /// The frame of the row's view, in the table.
        let view: CGRect
        /// The size the row's view needs to draw all of its words.
        let needs: CGSize
    }

    /// Every row on screen. A row off screen has no view yet.
    func placements() throws -> [Placement] {
        let table = try XCTUnwrap(table)
        let onScreen = table.rows(in: table.visibleRect)
        return (onScreen.location..<(onScreen.location + onScreen.length)).compactMap { row in
            guard let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) else { return nil }
            return Placement(row: row, slot: table.rect(ofRow: row), view: view.convert(view.bounds, to: table), needs: view.fittingSize)
        }
    }

    func scroll(toTop: Bool) throws {
        let table = try XCTUnwrap(table)
        table.scrollRowToVisible(toTop ? 0 : table.numberOfRows - 1)
        settle()
    }

    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }
}

/// A hub that holds every read of an older transcript page until the test lets it go.
final class HeldPagesHub: Hub, @unchecked Sendable {
    let base: RecordingHub
    private let lock = NSLock()
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var asked: [Page] = []

    init(_ base: RecordingHub) {
        self.base = base
    }

    var pages: [Page] { lock.withLock { asked } }

    func release() {
        let waiting = lock.withLock {
            open = true
            defer { waiters = [] }
            return waiters
        }
        for waiter in waiting { waiter.resume() }
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        lock.withLock { asked.append(page) }
        if page.before != nil { await hold() }
        return try await base.transcript(node, page)
    }

    private func hold() async {
        await withCheckedContinuation { continuation in
            let pass = lock.withLock {
                if !open { waiters.append(continuation) }
                return open
            }
            if pass { continuation.resume() }
        }
    }

    func world() async -> World { await base.world() }
    func patches() -> AsyncStream<WorldPatch> { base.patches() }
    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { await base.send(intent, from: surface) }
    func world(at moment: Date) async throws -> World { try await base.world(at: moment) }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { try await base.events(in: range, about: node) }
    func health() async -> [ProviderID: [Check]] { await base.health() }
}

@MainActor
final class ChatTests: XCTestCase {
    /// One turn as the provider reads it: the prompt, thinking, a tool call, the agent's words, thinking,
    /// a tool call, then the reply.
    static func turn(_ index: Int) -> [TranscriptItem] {
        let minute = index * 10
        let read = ToolCall(id: ToolCallID("t\(index)-read"), tool: "Read", verb: .read, summary: "Sources/Ring.swift")
        let build = ToolCall(id: ToolCallID("t\(index)-build"), tool: "Bash", verb: .run, summary: "swift build")
        return [
            row("t\(index)-prompt", .user, "prompt \(index)", minute: minute),
            row("t\(index)-thinking", .thinking, "Thought for 1.3 s", minute: minute + 1),
            step("t\(index)-read", read, minute: minute + 2),
            row("t\(index)-words", .assistant, "The ring reads its width.", minute: minute + 3),
            row("t\(index)-thinking-2", .thinking, "Thinking", minute: minute + 4),
            step("t\(index)-build", build, minute: minute + 5),
            row("t\(index)-reply", .assistant, "reply \(index)", minute: minute + 6),
        ]
    }

    static func step(_ id: String, _ call: ToolCall, minute: Int) -> TranscriptItem {
        var item = row(id, .tool, call.summary, minute: minute)
        item.tool = call
        return item
    }

    static func messages(_ rows: [TranscriptItem]) -> [String] {
        rows.filter { $0.role != .tool && $0.role != .thinking }.map(\.id)
    }

    /// A slash command and a line Claude Code wrote for itself are steps: Chat hides them until Show steps is
    /// on, and then draws each as one step line, never as a bubble of the person.
    func test_metaRowsAreSteps() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let command = row("command", .tool, "/compact", minute: 7)
        let caveat = row("caveat", .tool, "The command below was run directly in Claude Code.", minute: 8)
        let rows = Self.turn(0) + [command, caveat] + Self.turn(1)
        XCTAssertEqual([command, caveat].map(ChatRowKind.init), [.note, .note])
        XCTAssertTrue(ChatRowKind(command).isStep)
        XCTAssertEqual(ChatRowKind(Self.turn(0)[1]), .thinking, "thinking has its own role")
        XCTAssertEqual(ChatRowKind(Self.turn(0)[2]), .tool)

        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.open(halo)
        await controller.settle()
        let shown = controller.rows(of: halo).map(\.id)
        XCTAssertFalse(shown.contains("command") || shown.contains("caveat"), "hidden with the steps: \(shown)")
        XCTAssertEqual(shown, ["t0-prompt", "t0-words", "t0-reply", "t1-prompt", "t1-words", "t1-reply"])

        controller.setShowsSteps(true)
        await controller.settle()
        XCTAssertEqual(controller.rows(of: halo).map(\.id), rows.map(\.id), "Show steps shows them in their place")
    }

    func test_chatShowsOnlyMessagesByDefault() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let rows = (0..<3).flatMap(Self.turn)
        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        XCTAssertFalse(controller.showsSteps, "steps are hidden at launch")
        controller.open(halo)
        await controller.settle()
        let expected = [
            "t0-prompt", "t0-words", "t0-reply", "t1-prompt", "t1-words", "t1-reply", "t2-prompt", "t2-words", "t2-reply",
        ]
        XCTAssertEqual(controller.rows(of: halo).map(\.id), expected)
        XCTAssertEqual(controller.rows(of: halo).map(\.role), Array(repeating: [.user, .assistant, .assistant], count: 3).flatMap { $0 })

        let window = ChatWindow(controller)
        XCTAssertEqual(window.table?.numberOfRows, expected.count, "the list draws the messages and no step")
    }

    /// The newest page of a busy session can hold only steps. The chat still shows the last messages:
    /// it reads back until it has them.
    func test_chatShowsOnlyMessagesByDefault_pastPagesOfSteps() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let steps = { (name: String, minute: Int) in
            (0..<120).map { Self.step("\(name)-\($0)", ToolCall(id: ToolCallID("\(name)-\($0)"), tool: "Read", verb: .read, summary: "file \($0)"), minute: minute) }
        }
        let rows = [row("first", .user, "first prompt", minute: 0), row("answer", .assistant, "first reply", minute: 1)]
            + steps("early", 2) + [row("second", .user, "second prompt", minute: 3)] + steps("late", 4)
        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.open(halo)
        await controller.settle()
        XCTAssertEqual(controller.rows(of: halo).map(\.id), ["first", "answer", "second"])
    }

    func test_showStepsRevealsThinkingAndTools() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let rows = (0..<3).flatMap(Self.turn)
        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.open(halo)
        await controller.settle()
        let window = ChatWindow(controller)
        XCTAssertEqual(window.table?.numberOfRows, 9)

        controller.setShowsSteps(true)
        await controller.settle()
        window.settle()
        XCTAssertEqual(controller.rows(of: halo).map(\.id), rows.map(\.id), "every row, in the order of the transcript")
        XCTAssertEqual(controller.rows(of: halo).filter { $0.role == .thinking }.count, 6, "thinking rows")
        XCTAssertEqual(controller.rows(of: halo).filter { $0.tool != nil }.count, 6, "tool rows")
        XCTAssertEqual(window.table?.numberOfRows, rows.count)

        let toggle = try XCTUnwrap(window.element(named: "Show steps"), "the Chat header has a Show steps switch")
        XCTAssertEqual(toggle.value, "1")
        XCTAssertTrue(toggle.press())
        window.settle()
        XCTAssertFalse(controller.showsSteps)
        XCTAssertEqual(window.table?.numberOfRows, 9)
        XCTAssertTrue(try XCTUnwrap(window.element(named: "Show steps")).press())
        window.settle()
        XCTAssertTrue(controller.showsSteps)
        XCTAssertEqual(window.table?.numberOfRows, rows.count)

        let other = try hub.fixed.id("web-perf")
        hub.transcript(other, rows: Self.turn(7))
        controller.open(other)
        await controller.settle()
        XCTAssertTrue(controller.showsSteps, "the choice holds for the window, on every node")
        XCTAssertEqual(controller.rows(of: other).count, 7)
        XCTAssertFalse(InspectorController(hub: hub, world: hub.fixed).showsSteps, "another window starts with steps hidden")
    }

    static let path = "/Users/dev/code/lantern/Sources/LanternKit/Gauges/Rendering/RingGaugeRenderer+Accessibility.swift"
    static let command = "cd /Users/dev/code/lantern && swift build --product LanternApp 2>&1 | grep -E 'error|warning' | sort | uniq -c | head -40"
    static let wrapped = "The gauge renderer now reads the ring width from the layout anchor, so the summary strip keeps its margin "
        + "when the panel is narrow, and the last line of this paragraph wraps onto one more line of text."
    static let markdown = """
        ## What changed

        \(wrapped)

        - `Sources/LanternKit/Gauges/Rendering/RingGaugeRenderer+Accessibility.swift`: the ring reads the anchor.
        - `Sources/LanternApp/Windows/Inspector/Panels/Summary/SummaryStripLayoutEngine.swift`: the strip keeps its margin.

        ```swift
        func render() {
            let gauge = ring(42)
        }
        ```

        | Part | Before | After |
        | --- | --- | --- |
        | ring | 120 ms | 12 ms |

        **Next:** \(wrapped)
        """

    /// The rows of the reported overlap: wrapped text, then two long one-line tool rows, then more text.
    static func longRows() -> [TranscriptItem] {
        let read = ToolCall(id: ToolCallID("read"), tool: "Read", verb: .read, summary: path, paths: [path])
        let build = ToolCall(id: ToolCallID("build"), tool: "Bash", verb: .run, summary: command)
        let short = ToolCall(id: ToolCallID("short"), tool: "Bash", verb: .run, summary: "ls")
        var peer = row("peer", .peer, wrapped, minute: 8)
        peer.from = NodeID("claude-code/session/none")
        return [
            row("prompt", .user, "Please fix the ring. " + wrapped, minute: 0),
            row("words", .assistant, wrapped + " " + wrapped, minute: 1),
            step("read", read, minute: 2),
            step("build", build, minute: 3),
            row("thinking", .tool, wrapped + " " + wrapped + " " + wrapped + " " + wrapped, minute: 4),
            row("reply", .assistant, markdown, minute: 5),
            step("short", short, minute: 6),
            row("last", .assistant, wrapped, minute: 7),
            peer,
        ]
    }

    func test_longRowsNeverOverlap() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        hub.transcript(halo, rows: Self.longRows())
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.setShowsSteps(true)
        controller.open(halo)
        await controller.settle()
        let window = ChatWindow(controller, size: CGSize(width: 660, height: 1_400))
        for width in [420.0, 360.0, 640.0, 420.0] {
            controller.resize(to: width)
            window.settle()
            var slots: [Int: CGRect] = [:]
            for top in [false, true] {
                try window.scroll(toTop: top)
                let placed = try assertNoOverlap(window, "at \(Int(width)) pt, \(top ? "top" : "bottom")")
                for row in placed { slots[row.row] = row.slot }
            }
            XCTAssertEqual(slots.keys.sorted(), Array(0..<9), "every row came on screen at \(Int(width)) pt")
            let line = try XCTUnwrap(slots[6]?.height)
            XCTAssertEqual(slots[2]?.height, line, "a long file path stays on one line")
            XCTAssertEqual(slots[3]?.height, line, "a long command stays on one line")
            XCTAssertGreaterThan(try XCTUnwrap(slots[1]?.height), 2 * line, "the text above the tool rows wraps")
        }

        controller.setShowsSteps(false)
        window.settle()
        XCTAssertEqual(window.table?.numberOfRows, 5)
        try assertNoOverlap(window, "with steps hidden")
    }

    /// Each row's view sits inside its slot, needs no more room than it has, and no slot reaches into the next.
    @discardableResult
    private func assertNoOverlap(
        _ window: ChatWindow, _ when: String, file: StaticString = #filePath, line: UInt = #line
    ) throws -> [ChatWindow.Placement] {
        let placed = try window.placements()
        XCTAssertFalse(placed.isEmpty, "no row on screen \(when)", file: file, line: line)
        for row in placed {
            let name = "row \(row.row) \(when)"
            XCTAssertTrue(row.slot.insetBy(dx: -0.5, dy: -0.5).contains(row.view), "\(name): its view \(row.view) leaves its slot \(row.slot)", file: file, line: line)
            XCTAssertEqual(row.view.width, row.slot.width, accuracy: 0.5, "\(name): its view is as wide as the table", file: file, line: line)
            XCTAssertLessThanOrEqual(row.needs.width, row.view.width + 0.5, "\(name): its words pass its sides", file: file, line: line)
            XCTAssertLessThanOrEqual(row.needs.height, row.view.height + 0.5, "\(name): its words pass its bottom, onto the next row", file: file, line: line)
            XCTAssertGreaterThanOrEqual(row.needs.height, row.view.height - 1, "\(name): its slot is taller than its words", file: file, line: line)
        }
        for (above, below) in zip(placed, placed.dropFirst()) {
            XCTAssertLessThanOrEqual(above.slot.maxY, below.slot.minY + 0.5, "row \(above.row) reaches into row \(below.row) \(when)", file: file, line: line)
        }
        return placed
    }

    /// Card item 4: the last messages show first, while the pages before them are still being read.
    func test_chatShowsTheLastMessagesBeforeTheOlderOnes() async throws {
        let base = try RecordingHub.busy()
        let halo = try base.fixed.id("halo-core")
        let rows = (0..<6).flatMap { turn -> [TranscriptItem] in
            let steps = (0..<30).map { Self.step("t\(turn)-step-\($0)", ToolCall(id: ToolCallID("t\(turn)-\($0)"), tool: "Read", verb: .read, summary: "file \($0)"), minute: turn * 40 + 1 + $0) }
            return [row("t\(turn)-prompt", .user, "prompt \(turn)", minute: turn * 40)] + steps + [row("t\(turn)-reply", .assistant, "reply \(turn)", minute: turn * 40 + 35)]
        }
        base.transcript(halo, rows: rows)
        let hub = HeldPagesHub(base)
        let controller = InspectorController(hub: hub, world: base.fixed)
        controller.open(halo)
        for _ in 0..<1_000 where controller.rows(of: halo).isEmpty { await Task.yield() }
        let newest = Self.messages(Array(rows.suffix(50)))
        XCTAssertEqual(newest, ["t4-reply", "t5-prompt", "t5-reply"])
        XCTAssertEqual(controller.rows(of: halo).map(\.id), newest, "the newest page shows while the page before it is held")
        XCTAssertEqual(hub.pages.first, Page(limit: 50))

        hub.release()
        await controller.settle()
        XCTAssertEqual(controller.rows(of: halo).map(\.id), Self.messages(rows))
        XCTAssertEqual(hub.pages.dropFirst().first?.before, rows.suffix(50).first?.id, "the page before starts at the oldest row read")
        XCTAssertEqual(hub.pages.filter { $0.before == nil }.count, 1, "opening Chat reads the newest page once")
    }

    /// The list stays at its bottom when a message arrives, and at the row the person reads when older rows load.
    func test_listFollowsNewMessagesAndKeepsItsPlace() async throws {
        let hub = try RecordingHub.busy()
        let halo = try hub.fixed.id("halo-core")
        let rows = (0..<120).map { row("m\($0)", $0 % 2 == 0 ? .user : .assistant, "Message \($0). " + Self.wrapped, minute: $0) }
        hub.transcript(halo, rows: rows)
        let controller = InspectorController(hub: hub, world: hub.fixed)
        controller.open(halo)
        await controller.settle()
        let window = ChatWindow(controller)
        let table = try XCTUnwrap(window.table)
        XCTAssertEqual(table.numberOfRows, 50)
        XCTAssertEqual(table.visibleRect.maxY, table.frame.height, accuracy: 1, "the chat opens at its newest message")

        var patch = WorldPatch(at: hub.fixed.at)
        patch.nodes = [try XCTUnwrap(hub.fixed.nodes[halo])]
        hub.transcript(halo, rows: rows + [row("new", .assistant, "A new reply. " + Self.wrapped, minute: 121)])
        controller.apply(patch)
        await controller.settle()
        window.settle()
        XCTAssertEqual(table.numberOfRows, 51)
        XCTAssertEqual(table.visibleRect.maxY, table.frame.height, accuracy: 1, "a new message comes into view")
        XCTAssertTrue(table.rows(in: table.visibleRect).contains(50))

        table.scrollRowToVisible(12)
        window.settle()
        let reading = table.row(at: CGPoint(x: 0, y: table.visibleRect.minY + 1))
        let id = controller.rows(of: halo)[reading].id
        let into = table.visibleRect.minY - table.rect(ofRow: reading).minY
        controller.loadOlder(halo)
        await controller.settle()
        window.settle()
        XCTAssertGreaterThan(table.numberOfRows, 51, "older messages loaded")
        let moved = try XCTUnwrap(controller.rows(of: halo).firstIndex { $0.id == id })
        XCTAssertGreaterThan(moved, reading)
        XCTAssertEqual(table.visibleRect.minY - table.rect(ofRow: moved).minY, into, accuracy: 1, "the row the person reads stays in place")
        try assertNoOverlap(window, "after older messages loaded")
    }
}
#endif
