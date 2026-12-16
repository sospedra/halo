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

/// Which lines of a file make the transcript of a node.
enum LineFilter: Sendable {
    case session                 // the session's own lines, without subagent sidechains
    case whole                   // a subagent's own file
    case agent(String)           // one subagent's sidechain lines inside its parent's file
}

/// `transcript(_:_:)`: the newest items first, and older pages on request. Only this path decodes full lines.
enum TranscriptPages {
    static func page(_ url: URL, _ page: Page, filter: LineFilter) -> [TranscriptItem] {
        let newestFirst = TailLines(url).lazy.flatMap { items(from: $0, filter: filter).reversed() }
        guard let before = page.before else { return Array(newestFirst.prefix(page.limit)) }
        return Array(newestFirst.drop { $0.id != before }.dropFirst().prefix(page.limit))
    }

    /// The rows of one line: user text, assistant text, tool calls, and messages from other sessions.
    static func items(from line: Data, filter: LineFilter) -> [TranscriptItem] {
        guard let value = JSONValue.parse(line), let type = value.text("type"),
              TranscriptLine.messageTypes.contains(type), let uuid = value.text("uuid"),
              belongs(value, filter) else { return [] }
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
            item(block, Stamp(id: index == 0 ? uuid : "\(uuid).\(index)", at: at, role: role))
        }
    }

    /// Where a row comes from: its id, its time and who wrote it.
    struct Stamp {
        let id: String
        let at: Date
        let role: TranscriptItem.Role
    }

    private static func belongs(_ value: JSONValue, _ filter: LineFilter) -> Bool {
        switch filter {
        case .session: value["isSidechain"]?.bool != true
        case .whole: true
        case .agent(let agent): value.text("agentId") == agent
        }
    }

    private static func item(_ block: JSONValue, _ stamp: Stamp) -> TranscriptItem? {
        switch block.text("type") {
        case "text":
            return TranscriptItem(id: stamp.id, at: stamp.at, role: stamp.role, text: block.text("text") ?? "")
        case "tool_use":
            let tool = block.text("name") ?? "tool"
            let call = ToolTable.call(id: block.text("id") ?? stamp.id, tool: tool, input: block["input"] ?? .object([:]))
            return TranscriptItem(id: stamp.id, at: stamp.at, role: .tool, text: call.summary, tool: call)
        default:
            return nil
        }
    }
}
