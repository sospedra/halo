import Foundation
import HaloKit

/// The few facts of one transcript line that the mapping needs. Found by key scanning, never by decoding the line.
struct TranscriptLine: Sendable {
    static let topKeys: Set<String> = [
        "type", "uuid", "timestamp", "cwd", "message", "origin", "customTitle", "aiTitle", "agentName",
    ]
    static let messageKeys: Set<String> = ["id", "model", "usage", "content"]
    static let messageTypes: Set<String> = ["user", "assistant"]

    var type: String
    var uuid: String?
    var at: Date?
    var cwd: String?
    var messageID: String?
    var model: String?
    var usage: TokenCount?
    var title: String?
    var origin: JSONValue?
    var content: JSONValue?       // decoded only for a message from another session

    static func parse(_ line: Data) -> TranscriptLine? {
        let keys = KeyScanner.scan(line, keys: topKeys)
        guard let type = keys.string("type") else { return nil }
        var parsed = TranscriptLine(type: type, uuid: keys.string("uuid"), cwd: keys.string("cwd"))
        parsed.at = keys.string("timestamp").flatMap(Self.date)
        parsed.title = keys.string("customTitle") ?? keys.string("agentName") ?? keys.string("aiTitle")
        guard messageTypes.contains(type) else { return parsed }
        parsed.origin = keys.value("origin")
        let message = keys.keys("message", messageKeys)
        parsed.messageID = message?.string("id")
        parsed.model = message?.string("model")
        parsed.usage = message?.value("usage").flatMap(Self.tokens)
        if parsed.isPeerMessage { parsed.content = message?.value("content") }
        return parsed
    }

    var isMessage: Bool { Self.messageTypes.contains(type) && uuid != nil }
    var isPeerMessage: Bool { origin?.text("kind") == "peer" }

    static func tokens(_ usage: JSONValue) -> TokenCount? {
        let count = { (key: String) in Self.count(usage[key]?.number) }
        guard usage["input_tokens"] != nil || usage["output_tokens"] != nil else { return nil }
        return TokenCount(
            input: count("input_tokens"), output: count("output_tokens"),
            cacheRead: count("cache_read_input_tokens"), cacheWrite: count("cache_creation_input_tokens")
        )
    }

    /// No message has a trillion tokens. Sums of counts in this range never overflow.
    static let countLimit = 1e12

    /// A count from a line: a number from 0 to `countLimit`. Anything else, also not finite, counts as 0.
    static func count(_ number: Double?) -> Int {
        guard let number, number >= 0, number <= countLimit else { return 0 }
        return Int(number)
    }

    static func date(_ text: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    /// The text of a message from another session.
    var peerText: String {
        Self.peerText(origin: origin, content: content)
    }

    /// A message's body, or the text inside the delivery wrapper when the sender gave no body.
    static func peerText(origin: JSONValue?, content: JSONValue?) -> String {
        if let body = origin?.text("body") { return body }
        let text = content?.string ?? content?.array?.compactMap { $0.text("text") }.joined(separator: "\n") ?? ""
        if let inner = Line.tagged("cross-session-message", in: text) { return inner.trimmingCharacters(in: .newlines) }
        let lines = text.components(separatedBy: "\n\n").first?.components(separatedBy: "\n") ?? []
        return lines.dropFirst().joined(separator: "\n")
    }
}

/// Where a transcript sits: `<projects>/<folder>/<session>.jsonl`, or a subagent's
/// `<projects>/<folder>/<session>/subagents/agent-<id>.jsonl`.
struct TranscriptPath: Sendable, Hashable {
    let path: String
    let session: String
    let agent: String?

    init?(_ url: URL, under roots: [URL]) {
        let file = url.standardizedFileURL.path
        guard file.hasSuffix(".jsonl"),
              let root = roots.map({ $0.standardizedFileURL.path + "/" }).first(where: file.hasPrefix) else { return nil }
        let parts = file.dropFirst(root.count).split(separator: "/").map(String.init)
        guard let parsed = Self.parts(parts) else { return nil }
        path = file
        session = parsed.session
        agent = parsed.agent
    }

    private static func parts(_ parts: [String]) -> (session: String, agent: String?)? {
        switch parts.count {
        case 2: (String(parts[1].dropLast(".jsonl".count)), nil)
        case 4 where parts[2] == "subagents" && parts[3].hasPrefix("agent-"):
            (parts[1], String(parts[3].dropFirst("agent-".count).dropLast(".jsonl".count)))
        default: nil
        }
    }
}

/// How far a transcript has been read: the file's inode and the byte offset after the last complete line.
public struct FileMark: Codable, Sendable, Equatable {
    public var inode: UInt64
    public var offset: UInt64

    public init(inode: UInt64, offset: UInt64) {
        self.inode = inode
        self.offset = offset
    }
}

/// C4: reads the complete lines after a stored offset, with pread in 64 KB chunks, so no byte is read twice.
/// A changed inode, or a file shorter than the offset, means a rewrite: reading starts again from 0.
enum TranscriptReader {
    static let chunkSize = 64 * 1024

    struct Result {
        let lines: [Data]
        let mark: FileMark
        let fromStart: Bool
    }

    static func read(_ path: String, from mark: FileMark?) -> Result? {
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { return nil }
        let inode = UInt64(status.st_ino)
        let size = UInt64(status.st_size)
        let kept = mark.flatMap { $0.inode == inode && $0.offset <= size ? $0.offset : nil }
        let start = kept ?? 0
        let (lines, end) = readLines(descriptor, from: start, to: size)
        return Result(lines: lines, mark: FileMark(inode: inode, offset: end), fromStart: start == 0)
    }

    /// Complete lines from `start` up to `size`. A line with no newline yet stays for the next read.
    private static func readLines(_ descriptor: Int32, from start: UInt64, to size: UInt64) -> ([Data], UInt64) {
        var lines: [Data] = []
        var pending = Data()
        var offset = start
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while offset < size {
            let count = pread(descriptor, &buffer, chunkSize, off_t(offset))
            guard count > 0 else { break }
            offset += UInt64(count)
            pending.append(contentsOf: buffer[0..<count])
            lines += split(&pending)
        }
        return (lines, offset - UInt64(pending.count))
    }

    /// Takes the complete lines out of `pending` and leaves the incomplete rest.
    private static func split(_ pending: inout Data) -> [Data] {
        guard let last = pending.lastIndex(of: Byte.newline) else { return [] }
        let complete = pending[pending.startIndex..<last]
        let lines = complete.split(separator: Byte.newline).map { Data($0) }
        pending = Data(pending[(last + 1)...])
        return lines
    }
}

/// Stored offsets per transcript path. A JSON file keeps them across restarts.
/// It may lag behind the events: reading a line again gives the same event ids, so the store keeps one.
final class OffsetBook: Sendable {
    private let marks: Locked<[String: FileMark]>
    private let dirty = Locked(false)
    private let file: URL?

    init(file: URL?) {
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: FileMark].self, from: $0) }
        marks = Locked(stored ?? [:])
    }

    func mark(_ path: String) -> FileMark? {
        marks.read { $0[path] }
    }

    func save(_ mark: FileMark, for path: String) {
        marks.write { $0[path] = mark }
        dirty.write { $0 = true }
    }

    func flush() {
        guard let file, dirty.write({ flag in defer { flag = false }; return flag }) else { return }
        guard let data = try? JSONEncoder().encode(marks.read { $0 }) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// One read of one transcript, ready for the mapping.
struct TranscriptBatch: Sendable {
    let file: TranscriptPath
    let lines: [TranscriptLine]
    let fromStart: Bool
    let live: Bool               // false while the provider catches up at start
    let modified: Date
}
