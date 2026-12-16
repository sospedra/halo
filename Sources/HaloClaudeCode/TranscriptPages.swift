import Foundation
import HaloKit

/// The lines of a file from its end to its start, read in 256 KB chunks (C4, for the inspector).
struct TailLines: Sequence, IteratorProtocol {
    static let chunkSize: UInt64 = 256 * 1024

    private let handle: FileHandle?
    private var position: UInt64
    private var carry = Data()
    private var ready: [Data] = []

    init(_ url: URL) {
        handle = try? FileHandle(forReadingFrom: url)
        position = (try? handle?.seekToEnd()) ?? 0
    }

    mutating func next() -> Data? {
        while ready.isEmpty, position > 0 {
            loadChunk()
        }
        return ready.popLast()
    }

    /// Reads the chunk before `position`. Its first piece may be the end of a line that starts earlier.
    private mutating func loadChunk() {
        let size = Swift.min(Self.chunkSize, position)
        position -= size
        try? handle?.seek(toOffset: position)
        let chunk = ((try? handle?.read(upToCount: Int(size))) ?? nil) ?? Data()
        var pieces = (chunk + carry).split(separator: Byte.newline, omittingEmptySubsequences: false)
        carry = position > 0 && !pieces.isEmpty ? Data(pieces.removeFirst()) : Data()
        ready = pieces.filter { !$0.isEmpty }.map { Data($0) }
        if position == 0 { try? handle?.close() }
    }
}

/// `transcript(_:_:)`: the newest items first, and older pages on request. Only this path decodes full lines.
enum TranscriptPages {
    static func page(_ url: URL, _ page: Page, agent: String?) -> [TranscriptItem] {
        let newestFirst = TailLines(url).lazy.flatMap { items(from: $0, agent: agent).reversed() }
        guard let before = page.before else { return Array(newestFirst.prefix(page.limit)) }
        return Array(newestFirst.drop { $0.id != before }.dropFirst().prefix(page.limit))
    }

    /// The rows of one line: user text, assistant text, tool calls, and messages from other sessions.
    /// `agent` keeps only that subagent's sidechain lines. Without it, sidechain lines are left out.
    static func items(from line: Data, agent: String?) -> [TranscriptItem] {
        guard let value = JSONValue.parse(line), let type = value.text("type"),
              TranscriptLine.messageTypes.contains(type), let uuid = value.text("uuid"),
              belongs(value, to: agent) else { return [] }
        let at = value.text("timestamp").flatMap(TranscriptLine.date) ?? .distantPast
        let content = value["message"]?["content"]
        if value["origin"]?.text("kind") == "peer" {
            let text = TranscriptLine.peerText(origin: value["origin"], content: content)
            return [TranscriptItem(id: uuid, at: at, role: .peer, text: text)]
        }
        let role: TranscriptItem.Role = type == "user" ? .user : .assistant
        if let text = content?.string { return [TranscriptItem(id: uuid, at: at, role: role, text: text)] }
        let blocks = content?.array ?? []
        return blocks.enumerated().compactMap { index, block in
            item(block, id: index == 0 ? uuid : "\(uuid).\(index)", at: at, role: role)
        }
    }

    private static func belongs(_ value: JSONValue, to agent: String?) -> Bool {
        guard let agent else { return value["isSidechain"]?.bool != true }
        return value.text("agentId") == agent
    }

    private static func item(_ block: JSONValue, id: String, at: Date, role: TranscriptItem.Role) -> TranscriptItem? {
        switch block.text("type") {
        case "text":
            return TranscriptItem(id: id, at: at, role: role, text: block.text("text") ?? "")
        case "tool_use":
            let tool = block.text("name") ?? "tool"
            let call = ToolTable.call(id: block.text("id") ?? id, tool: tool, input: block["input"] ?? .object([:]), by: nil)
            return TranscriptItem(id: id, at: at, role: .tool, text: call.summary, tool: call)
        default:
            return nil
        }
    }
}
