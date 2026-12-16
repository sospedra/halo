import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// Renders the permission cards of the needs-you board offscreen into .build/permission-cards.png,
/// to read side by side with the Keys and Graph boards.
@MainActor final class CardRenderTests: XCTestCase {
    func test_rendersPermissionCards() throws {
        let world = try Scenes.world("needs-you")
        let board = AskBoard(looks: TestLooks(), world: world)
        let rows = board.requests
        let now = try XCTUnwrap(rows.last?.since).addingTimeInterval(120)
        let actions = AskActions(send: { _ in })
        let wait = WaitRow(node: NeedsYou.perf, name: "web-perf", finish: .sierra,
                           call: ToolCall(id: ToolCallID("q"), tool: "AskUserQuestion", verb: .other, summary: "Which database?"),
                           since: now.addingTimeInterval(-40), hasTerminal: true)
        let edit = try input(["file_path": "/tmp/p/auth.ts", "old_string": "const limit = 3\n", "new_string": "const limit = 5\n"])
        var editRow = try XCTUnwrap(rows.last)
        editRow = AskRow(id: editRow.id, node: editRow.node, name: editRow.name, finish: .lavender,
                         call: ToolCall(id: ToolCallID("e"), tool: "Edit", verb: .write, summary: "/tmp/p/auth.ts", paths: ["/tmp/p/auth.ts"]),
                         folder: "/tmp/p", rule: nil, since: editRow.since, hint: nil)
        let sheet = HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(rows) { NodeCard(row: $0, now: now, actions: actions) }
                WaitCard(row: wait, actions: actions).frame(width: Metrics.Card.nodeWidth)
            }
            VStack(alignment: .leading, spacing: 24) {
                InspectorCard(row: editRow, input: edit, actions: actions).frame(width: 420)
                InspectorCard(row: rows[0], actions: actions).frame(width: 420)
            }
            MenuBarRequests(board: board, actions: actions).frame(width: 320)
        }
        .padding(32)
        .background(Tokens.Sky.tone.color)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertGreaterThan(image.width, 900)
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "permission-cards.png"))
    }

}
