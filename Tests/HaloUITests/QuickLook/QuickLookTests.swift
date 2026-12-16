import AppKit
import HaloKit
import HaloUI
import XCTest

/// A panel that records what it was asked to show.
@MainActor final class FakePanel: QuickLookPanel {
    private(set) var shown: [QuickLookItem] = []
    private(set) var closes = 0
    private(set) var isShown = false

    func show(_ item: QuickLookItem) {
        shown.append(item)
        isShown = true
    }

    func close() {
        closes += 1
        isShown = false
    }
}

/// A hub with a fixed World, one transcript and a list of events.
struct FakeHub: Hub {
    var fixed: World
    var items: [TranscriptItem] = []
    var log: [Event] = []

    func world() async -> World { fixed }
    func patches() -> AsyncStream<WorldPatch> { AsyncStream { $0.finish() } }
    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { .accepted }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { Array(items.prefix(page.limit)) }
    func world(at moment: Date) async throws -> World { fixed }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        log.filter { range.contains($0.at) && (node == nil || $0.subject == node) }
    }

    func health() async -> [ProviderID: [Check]] { [:] }
}

/// K16: Space on the focused node opens Quick Look.
@MainActor final class QuickLookTests: XCTestCase {
    let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let claude = ProviderID("claude-code")
    let lantern = ProjectID("/Users/dev/code/lantern")
    let session = NodeID("claude-code/session/s1")
    let subagent = NodeID("claude-code/subagent/a1")
    let connection = NodeID("claude-code/connection/linear@/Users/dev/code/lantern")
    let process = NodeID("system/process/41201")
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "halo-2c-\(UUID().uuidString.prefix(8))")

    override nonisolated func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: characters == " " ? 49 : 0
        )!
    }

    func node(_ id: NodeID, _ kind: NodeKind, _ name: String) -> Node {
        Node(id: id, kind: kind, provider: claude, project: lantern, name: name, state: "", since: at)
    }

    func owned(_ node: Node) -> Node {
        var owned = node
        owned.owner = session
        return owned
    }

    /// A session that wrote a markdown file, a subagent, a connection both call, and a process.
    func world(artifactAt path: String) -> (World, NodeID) {
        var world = World(at: at)
        var artifact = owned(node(NodeID("claude-code/artifact/\(path)"), .artifact, URL(filePath: path).lastPathComponent))
        artifact.facts.path = path
        let nodes = [
            node(session, .session, "web-perf"), owned(node(subagent, .subagent, "explore")),
            node(connection, .connection, "linear"), owned(node(process, .process, "next dev")), artifact,
        ]
        for node in nodes { world.nodes[node.id] = node }
        for caller in [session, subagent] {
            let edge = Edge(from: caller, to: connection, kind: .uses, last: at)
            world.edges[edge.id] = edge
        }
        return (world, artifact.id)
    }

    func written(_ name: String) throws -> URL {
        let file = folder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Tech spec\n\nThe graph draws every session.\n".utf8).write(to: file)
        return file
    }

    func test_K16_spaceOpensQuickLookOnAnArtifact() async throws {
        let file = try written("tech-spec.md")
        let (world, artifact) = world(artifactAt: file.path)
        let panel = FakePanel()
        let quickLook = QuickLook(hub: FakeHub(fixed: world), panel: panel)

        let opening = quickLook.keyDown(key(" "), on: artifact)
        XCTAssertNotNil(opening, "Space was not taken")
        await opening?.value
        XCTAssertEqual(panel.shown, [.file(file)])
        XCTAssertTrue(panel.isShown)

        await quickLook.keyDown(key(" "), on: artifact)?.value
        XCTAssertFalse(panel.isShown, "Space again did not close Quick Look")
        XCTAssertEqual(panel.closes, 1)
    }

    func test_K16_otherKeysAndModifiedSpacePassThrough() async throws {
        let (world, artifact) = world(artifactAt: try written("notes.md").path)
        let panel = FakePanel()
        let quickLook = QuickLook(hub: FakeHub(fixed: world), panel: panel)

        XCTAssertNil(quickLook.keyDown(key("a"), on: artifact))
        XCTAssertNil(quickLook.keyDown(key(" ", .command), on: artifact))
        XCTAssertNil(quickLook.keyDown(key(" ", .shift), on: artifact))
        XCTAssertEqual(panel.shown, [])
    }

    func test_K16_sessionShowsItsLastAnswer() async throws {
        let (world, _) = world(artifactAt: "/Users/dev/code/lantern/missing.md")
        let items = [
            TranscriptItem(id: "u3", at: at, role: .tool, text: "swift test"),
            TranscriptItem(id: "u2", at: at, role: .assistant, text: "All 42 tests pass. The cache is warm now."),
            TranscriptItem(id: "u1", at: at, role: .assistant, text: "Running the tests."),
        ]
        let panel = FakePanel()
        await QuickLook(hub: FakeHub(fixed: world, items: items), panel: panel).toggle(session)
        XCTAssertEqual(panel.shown, [.text(title: "web-perf", body: "All 42 tests pass. The cache is warm now.")])
    }

    func test_K16_connectionShowsItsToolList() async throws {
        let (world, _) = world(artifactAt: "/Users/dev/code/lantern/missing.md")
        let call = { (id: String, tool: String, by: NodeID) in
            let parts = tool.components(separatedBy: "__")
            let server = parts.count == 3 ? parts[1] : nil
            let made = ToolCall(id: ToolCallID(id), tool: tool, verb: server == nil ? .run : .call, summary: tool, server: server)
            return Event(id: EventID(id), at: self.at.addingTimeInterval(-60), provider: self.claude, subject: by, kind: .toolStarted(made))
        }
        let log = [
            call("c1", "mcp__linear__list_issues", session), call("c2", "mcp__linear__get_issue", session),
            call("c3", "mcp__linear__list_issues", subagent), call("c4", "mcp__linear__list_issues", subagent),
            call("c5", "Bash", session), call("c6", "mcp__github__get_pr", subagent),
        ]
        let panel = FakePanel()
        await QuickLook(hub: FakeHub(fixed: world, log: log), panel: panel).toggle(connection)
        XCTAssertEqual(panel.shown, [.text(title: "linear", body: "linear · 4 calls\nlist_issues  3\nget_issue  1")])
    }

    func test_K16_nodeWithNothingToShowOpensNothing() async throws {
        let (world, artifact) = world(artifactAt: folder.appending(path: "gone.md").path)
        let panel = FakePanel()
        let quickLook = QuickLook(hub: FakeHub(fixed: world), panel: panel)
        for id in [artifact, process, NodeID("claude-code/session/unknown")] {
            await quickLook.toggle(id)
        }
        await quickLook.toggle(nil)
        XCTAssertEqual(panel.shown, [])
    }

    /// While Quick Look shows, a new focus replaces the item, and a node with nothing to show closes it.
    func test_K16_openPanelFollowsTheFocus() async throws {
        let file = try written("tech-spec.md")
        let (world, artifact) = world(artifactAt: file.path)
        let items = [TranscriptItem(id: "u1", at: at, role: .assistant, text: "Done.")]
        let panel = FakePanel()
        let quickLook = QuickLook(hub: FakeHub(fixed: world, items: items), panel: panel)

        await quickLook.focusChanged(to: session)
        XCTAssertEqual(panel.shown, [], "a closed panel opened on a focus change")
        await quickLook.toggle(artifact)
        await quickLook.focusChanged(to: session)
        XCTAssertEqual(panel.shown, [.file(file), .text(title: "web-perf", body: "Done.")])
        await quickLook.focusChanged(to: process)
        XCTAssertFalse(panel.isShown)
    }
}
