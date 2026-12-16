import Foundation
import HaloKit

/// One row of the @ typeahead: a session or an artifact, with what a pick inserts.
public struct MentionCandidate: Sendable, Hashable, Identifiable {
    public let node: NodeID
    public let kind: NodeKind
    public let name: String
    public let project: String
    public let look: NodeLook
    public let lastActivity: Date
    public let insert: String

    public var id: NodeID { node }
}

/// A reference in the composer text. Only a session reference gets a footer line.
public struct Mention: Sendable, Hashable {
    public let node: NodeID
    public let token: String
    public let isSession: Bool
}

/// The composer of one session's Chat tab (§ Chat and references): text, references and the @ typeahead.
public struct Composer: Sendable, Equatable {
    public private(set) var text = ""
    public private(set) var mentions: [Mention] = []

    public init(text: String = "") {
        self.text = text
    }

    /// Claude Code's mention syntax: @name, or @"name with spaces".
    public static func token(for name: String) -> String {
        name.contains(where: \.isWhitespace) ? "@\"\(name)\"" : "@" + name
    }

    /// Replaces the text. A reference whose token left the text is dropped.
    public mutating func edit(_ next: String) {
        text = next
        mentions.removeAll { !next.contains($0.token) }
    }

    /// The word after the last @ at the end of the text, while the person types it. nil when no @ word is open.
    public var query: String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        let before = text[..<at].last
        guard before == nil || before?.isWhitespace == true else { return nil }
        let word = text[text.index(after: at)...]
        return word.contains(where: \.isWhitespace) ? nil : String(word)
    }

    /// Sessions and artifacts whose name matches the open @ word. Prefix matches first, then the most recent.
    public func candidates(in world: World, limit: Int = InspectorMetrics.typeaheadRows) -> [MentionCandidate] {
        guard let query = query?.lowercased() else { return [] }
        let looks = ChartLooks()
        let rows = world.nodes.values.compactMap { node -> (Int, MentionCandidate)? in
            let look = looks.look(of: node)
            guard Self.referable(node.kind), look != .gone else { return nil }
            let name = node.name.lowercased()
            let rank = name.hasPrefix(query) ? 0 : name.contains(query) || query.isEmpty ? 1 : nil
            return rank.map { ($0, Self.candidate(node, look)) }
        }
        let sorted = rows.sorted { ($0.0, $1.1.lastActivity, $0.1.name) < ($1.0, $0.1.lastActivity, $1.1.name) }
        return Array(sorted.prefix(limit).map(\.1))
    }

    /// Puts a picked row in the text, in place of the open @ word.
    public mutating func pick(_ candidate: MentionCandidate) {
        if let query { text.removeLast(query.count + 1) }
        insert(candidate)
    }

    /// Puts a reference to a node at the end of the text: ⌥-click on the graph, @ on a focused node, Reference in chat.
    public mutating func reference(_ node: NodeID, in world: World) {
        guard let found = world.nodes[node], Self.referable(found.kind) else { return }
        if query == "" { text.removeLast() }
        insert(Self.candidate(found, ChartLooks().look(of: found)))
    }

    private mutating func insert(_ candidate: MentionCandidate) {
        let gap = text.isEmpty || text.last?.isWhitespace == true ? "" : " "
        text += gap + candidate.insert + " "
        let session = candidate.kind != .artifact
        if !mentions.contains(where: { $0.node == candidate.node }) {
            mentions.append(Mention(node: candidate.node, token: candidate.insert, isSession: session))
        }
    }

    /// The session references still in the text, in the order they were inserted.
    public var sessionMentions: [NodeID] {
        mentions.filter { $0.isSession && text.contains($0.token) }.map(\.node)
    }

    /// One footer line per session reference: name, session ID and folder, as the Chat send chart adds them.
    public func footer(in world: World) -> [String] {
        let expanded = Chat.expand("", mentions: sessionMentions, in: world)
        return expanded.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// A slash command does not run through the inbox socket, so the composer shows a Focus terminal hint.
    public var showsSlashHint: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
    }

    /// The intent ↩ sends: send for a live session, resume with the expanded text for a dormant one (chart 11).
    public func intent(to node: NodeID, in world: World) -> Intent? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let target = world.nodes[node] else { return nil }
        guard ChartLooks().look(of: target) == .dormant else {
            return .send(node, text: body, mentions: sessionMentions)
        }
        return .resume(node, prompt: Chat.expand(body, mentions: sessionMentions, in: world))
    }

    static func referable(_ kind: NodeKind) -> Bool {
        kind == .session || kind == .teammate || kind == .artifact
    }

    /// A session inserts its mention. An artifact inserts its path.
    static func candidate(_ node: Node, _ look: NodeLook) -> MentionCandidate {
        let insert = node.kind == .artifact ? node.facts.path ?? node.name : token(for: node.name)
        return MentionCandidate(
            node: node.id, kind: node.kind, name: node.name, project: PageText.projectName(node.project),
            look: look, lastActivity: node.since, insert: insert
        )
    }
}
