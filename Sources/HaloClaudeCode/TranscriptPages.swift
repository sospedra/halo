import Foundation
import HaloKit

/// The lines of a file from an offset back to its start, read in 256 KB chunks (C4, for the inspector).
struct TailLines: Sequence, IteratorProtocol {
    static let chunkSize: UInt64 = 256 * 1024

    /// One line and the offset just past its last byte, where a later read goes on.
    struct Line {
        let bytes: Data
        let end: UInt64
    }

    /// The file's inode. A stored offset holds only for the same inode.
    let inode: UInt64
    private(set) var bytesRead: UInt64 = 0
    private let handle: FileHandle?
    private var position: UInt64
    private var carry = Data()
    private var ready: [Line] = []

    /// Starts at the end of the file, or at `offset` when the file is at least that long.
    init(_ url: URL, from offset: UInt64? = nil) {
        handle = try? FileHandle(forReadingFrom: url)
        let size = (try? handle?.seekToEnd()) ?? 0
        position = Swift.min(offset ?? size, size)
        var status = stat()
        inode = handle.map { fstat($0.fileDescriptor, &status) == 0 ? UInt64(status.st_ino) : 0 } ?? 0
    }

    mutating func next() -> Line? {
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
        bytesRead += UInt64(chunk.count)
        var pieces = (chunk + carry).split(separator: Byte.newline, omittingEmptySubsequences: false)
        let partial = position > 0 && !pieces.isEmpty ? Data(pieces.removeFirst()) : nil
        carry = partial ?? Data()
        ready = Self.lines(pieces, from: position + UInt64(partial.map { $0.count + 1 } ?? 0))
        if position == 0 { try? handle?.close() }
    }

    /// The pieces as lines with their end offsets. The first piece starts at `start`.
    private static func lines(_ pieces: [Data.SubSequence], from start: UInt64) -> [Line] {
        var offset = start
        return pieces.compactMap { piece in
            let end = offset + UInt64(piece.count)
            offset = end + 1
            return piece.isEmpty ? nil : Line(bytes: Data(piece), end: end)
        }
    }
}

/// Which lines of a file make the transcript of a node.
enum LineFilter: Sendable {
    case session                 // the session's own lines, without subagent sidechains
    case whole                   // a subagent's own file
    case agent(String)           // one subagent's sidechain lines inside its parent's file
}

/// Where the page after a row starts: the end of the row's line in its file.
struct PageMark: Sendable, Equatable {
    let inode: UInt64
    let end: UInt64
}

/// What the inspector's reads leave behind: where each served page ended, so the page before it reads on
/// from there, and how many bytes the reads took from disk.
final class PageBook: Sendable {
    static let capacity = 256

    private struct Marks: Sendable {
        var byRow: [String: PageMark] = [:]
        var order: [String] = []
    }

    private let marks = Locked(Marks())
    private let read = Locked<UInt64>(0)

    var bytesRead: UInt64 { read.read { $0 } }

    func count(_ bytes: UInt64) {
        read.write { $0 += bytes }
    }

    func mark(_ path: String, row: String) -> PageMark? {
        marks.read { $0.byRow[Self.key(path, row)] }
    }

    /// Keeps the newest marks. The oldest goes first, and a page without a mark reads from the end of its file.
    func save(_ mark: PageMark, _ path: String, row: String) {
        let key = Self.key(path, row)
        marks.write { marks in
            if marks.byRow.updateValue(mark, forKey: key) == nil { marks.order.append(key) }
            guard marks.order.count > Self.capacity else { return }
            marks.byRow[marks.order.removeFirst()] = nil
        }
    }

    private static func key(_ path: String, _ row: String) -> String {
        path + "\n" + row
    }
}

/// One page, and what reading it took.
struct PageReading {
    var items: [TranscriptItem] = []
    /// False until the read meets the row the page comes before. A first page has no such row.
    var started: Bool
    /// Where the line of the page's oldest row ends.
    var end: UInt64?
    var inode: UInt64 = 0
    var bytes: UInt64 = 0

    var mark: PageMark? { end.map { PageMark(inode: inode, end: $0) } }

    /// Adds the rows of one line, newest first: none up to the row the page comes before, then up to the limit.
    mutating func take(_ rows: [TranscriptItem], endingAt end: UInt64, _ page: Page) {
        let newestFirst = Array(rows.reversed())
        let cut = started ? nil : newestFirst.firstIndex { $0.id == page.before }
        guard started || cut != nil else { return }
        started = true
        let taken = newestFirst.dropFirst(cut.map { $0 + 1 } ?? 0).prefix(page.limit - items.count)
        guard !taken.isEmpty else { return }
        items += taken
        self.end = end
    }
}

/// `transcript(_:_:)`: the newest items first, and older pages on request. Only this path decodes full lines.
enum TranscriptPages {
    /// The page, read on from the mark of the row it comes before. When no mark holds, or the marked line
    /// does not carry that row, the read starts at the end of the file.
    static func page(_ source: (url: URL, filter: LineFilter), _ page: Page, book: PageBook) -> [TranscriptItem] {
        let path = source.url.path
        let marked = page.before.flatMap { book.mark(path, row: $0) }.map { read(source, page, from: $0) }
        let reading = marked?.started == true ? marked : read(source, page, from: nil)
        book.count((marked?.bytes ?? 0) + (marked?.started == true ? 0 : reading?.bytes ?? 0))
        guard let reading, let oldest = reading.items.last, let mark = reading.mark else { return reading?.items ?? [] }
        book.save(mark, path, row: oldest.id)
        return reading.items
    }

    static func read(_ source: (url: URL, filter: LineFilter), _ page: Page, from mark: PageMark?) -> PageReading {
        var lines = TailLines(source.url, from: mark?.end)
        var reading = PageReading(started: page.before == nil, inode: lines.inode)
        guard mark == nil || mark?.inode == lines.inode else { return reading }
        // A plain loop: a row's mark needs the offset of its line, which a lazy chain of rows drops.
        while reading.items.count < page.limit, let line = lines.next() {
            reading.take(items(from: line.bytes, filter: source.filter), endingAt: line.end, page)
        }
        reading.bytes = lines.bytesRead
        return reading
    }

    /// The top-level keys a row needs. A tool result's second copy, outside the message, is never decoded.
    static let lineKeys: Set<String> = [
        "type", "uuid", "timestamp", "isSidechain", "agentId", "origin", "message", "thinkingDurationMs",
    ]

    /// The rows of one line: user text, assistant text, thinking, tool calls, and messages from other sessions.
    static func items(from line: Data, filter: LineFilter) -> [TranscriptItem] {
        let keys = KeyScanner.scan(line, keys: lineKeys)
        guard let type = keys.string("type"), TranscriptLine.messageTypes.contains(type),
              let uuid = keys.string("uuid"), belongs(keys, filter) else { return [] }
        let at = keys.string("timestamp").flatMap(TranscriptLine.date) ?? .distantPast
        let content = keys.keys("message", ["content"])?.value("content")
        let origin = keys.value("origin")
        if origin?.text("kind") == "peer" {
            let text = TranscriptLine.peerText(origin: origin, content: content)
            return [TranscriptItem(id: uuid, at: at, role: .peer, text: text)]
        }
        let role: TranscriptItem.Role = type == "user" ? .user : .assistant
        if let text = content?.string { return [TranscriptItem(id: uuid, at: at, role: role, text: text)] }
        let thought = keys.value("thinkingDurationMs")?.number
        return (content?.array ?? []).enumerated().compactMap { index, block in
            item(block, Stamp(id: index == 0 ? uuid : "\(uuid).\(index)", at: at, role: role, thought: thought))
        }
    }

    /// Where a row comes from: its id, its time, who wrote it, and how long the thinking of its line took.
    struct Stamp {
        let id: String
        let at: Date
        let role: TranscriptItem.Role
        let thought: Double?
    }

    private static func belongs(_ keys: ScannedKeys, _ filter: LineFilter) -> Bool {
        switch filter {
        case .session: keys.value("isSidechain")?.bool != true
        case .whole: true
        case .agent(let agent): keys.string("agentId") == agent
        }
    }

    private static func item(_ block: JSONValue, _ stamp: Stamp) -> TranscriptItem? {
        switch block.text("type") {
        case "text":
            return TranscriptItem(id: stamp.id, at: stamp.at, role: stamp.role, text: block.text("text") ?? "")
        case "thinking", "redacted_thinking":
            return TranscriptItem(id: stamp.id, at: stamp.at, role: .tool, text: thinking(block, took: stamp.thought))
        case "tool_use":
            let tool = block.text("name") ?? "tool"
            let call = ToolTable.call(id: block.text("id") ?? stamp.id, tool: tool, input: block["input"] ?? .object([:]))
            return TranscriptItem(id: stamp.id, at: stamp.at, role: .tool, text: call.summary, tool: call)
        default:
            return nil
        }
    }

    /// The text of a thinking row: a step row with no tool call. Claude Code often stores the thinking
    /// without its words, so the row then says how long it took.
    static func thinking(_ block: JSONValue, took milliseconds: Double?) -> String {
        let words = (block.text("thinking") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.isEmpty else { return words }
        guard let milliseconds, milliseconds.isFinite, milliseconds >= 0 else { return "Thinking" }
        let seconds = milliseconds / 1_000
        return String(format: seconds < 10 ? "Thought for %.1f s" : "Thought for %.0f s", seconds)
    }
}
