import AppKit
import HaloKit

/// What Space shows for a node (K16).
public enum QuickLookItem: Sendable, Equatable {
    case file(URL)                              // the file of an artifact
    case text(title: String, body: String)      // the last answer of an agent, the tool list of a connection
}

/// The panel that shows an item. `SystemQuickLookPanel` is the real one. Tests pass a fake.
@MainActor public protocol QuickLookPanel: AnyObject {
    var isShown: Bool { get }
    func show(_ item: QuickLookItem)
    func close()
}

/// K16. Space on the focused node of the graph opens Quick Look: the file of an artifact, the last answer of a session,
/// the tool list of a connection. Space again closes it. While it shows, it follows the focus.
@MainActor public final class QuickLook {
    /// How far back a connection's calls count: a connection with no call for 24 h is gone.
    static let callWindow: TimeInterval = 24 * 3600
    /// The transcript items read to find the last answer.
    static let answerPage = Page(limit: 200)

    private let hub: any Hub
    private let panel: any QuickLookPanel

    public init(hub: any Hub, panel: any QuickLookPanel) {
        self.hub = hub
        self.panel = panel
    }

    /// The K16 key, Space by default, toggles Quick Look on the node. Any other key returns nil, so the caller passes it on.
    @discardableResult
    public func keyDown(_ event: NSEvent, on node: NodeID?, keyMap: KeyMap = .standard) -> Task<Void, Never>? {
        guard Self.isQuickLook(event, keyMap) else { return nil }
        return Task { await toggle(node) }
    }

    public func toggle(_ node: NodeID?) async {
        if panel.isShown { return panel.close() }
        await show(node)
    }

    /// While the panel shows, the newly focused node replaces its item. A node with nothing to show closes it.
    public func focusChanged(to node: NodeID?) async {
        guard panel.isShown else { return }
        guard let node, let item = await item(for: node) else { return panel.close() }
        panel.show(item)
    }

    /// What Space shows for a node, or nil when it has nothing to show, such as a process or a missing file.
    public func item(for id: NodeID) async -> QuickLookItem? {
        let world = await hub.world()
        guard let node = world.nodes[id] else { return nil }
        switch node.kind {
        case .artifact: return QuickLookContent.file(of: node)
        case .session, .subagent, .teammate: return await lastAnswer(of: node)
        case .connection: return await toolList(of: node, in: world)
        case .process: return nil
        }
    }

    private func show(_ node: NodeID?) async {
        guard let node, let item = await item(for: node) else { return }
        panel.show(item)
    }

    private func lastAnswer(of node: Node) async -> QuickLookItem? {
        let items = (try? await hub.transcript(node.id, Self.answerPage)) ?? []
        return QuickLookContent.lastAnswer(items).map { .text(title: node.name, body: $0) }
    }

    /// The calls of every agent that uses the connection, in the last 24 hours.
    private func toolList(of node: Node, in world: World) async -> QuickLookItem? {
        let range = DateInterval(start: world.at.addingTimeInterval(-Self.callWindow), end: world.at)
        let callers = world.edges.values.filter { $0.to == node.id && $0.kind == .uses }.map(\.from)
        var events: [Event] = []
        for caller in Set(callers) {
            events += (try? await hub.events(in: range, about: caller)) ?? []
        }
        return .text(title: node.name, body: QuickLookContent.toolList(server: node.name, events: events))
    }

    /// The key of K16 in the KeyMap: Space unless the person changed it.
    static func isQuickLook(_ event: NSEvent, _ keyMap: KeyMap) -> Bool {
        event.type == .keyDown && KeyChord(event: event) == keyMap.chord(.quickLook)
    }
}

/// The text Quick Look shows for a node, built from what the hub returns.
enum QuickLookContent {
    static func file(of node: Node) -> QuickLookItem? {
        guard let path = node.facts.path, FileManager.default.fileExists(atPath: path) else { return nil }
        return .file(URL(filePath: path))
    }

    /// The newest assistant text. A transcript page comes newest first.
    static func lastAnswer(_ items: [TranscriptItem]) -> String? {
        items.first { $0.role == .assistant && !$0.text.isEmpty }?.text
    }

    /// One line per tool of the server, the most called first, such as "list_issues  4".
    static func toolList(server: String, events: [Event]) -> String {
        let tools = events.compactMap { event -> String? in
            guard case .toolStarted(let call) = event.kind, call.server == server else { return nil }
            return toolName(call.tool, server: server)
        }
        let counts = Dictionary(tools.map { ($0, 1) }, uniquingKeysWith: +)
        let rows = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key)  \($0.value)" }
        let total = tools.count == 1 ? "1 call" : "\(tools.count) calls"
        return ([server + " · " + total] + rows).joined(separator: "\n")
    }

    /// The part of a tool name after the server's name, such as "list_issues" in "mcp__linear__list_issues".
    static func toolName(_ tool: String, server: String) -> String {
        guard let end = tool.range(of: server, options: .backwards)?.upperBound else { return tool }
        let rest = tool[end...].drop { "_.:/-".contains($0) }
        return rest.isEmpty ? tool : String(rest)
    }
}
