import Darwin
import Foundation
import HaloKit

/// How `deliver` reaches an inbox socket and how long it reads the receiver's transcript.
/// Tests swap it with `InboxWire.$current.withValue(_:operation:)`, so they never touch a real socket or clock.
public struct InboxWire: Sendable {
    /// Writes the lines to the socket at the path, then closes it.
    public var write: @Sendable (_ socket: String, _ lines: [Data]) async throws -> Void
    /// The wait between two reads of the transcript.
    public var pause: @Sendable () async -> Void
    /// Reads of the transcript before silence counts as no answer.
    public var polls: Int
    /// Reads after a queue line with no dequeue before the message counts as held.
    public var grace: Int

    public init(
        write: @escaping @Sendable (String, [Data]) async throws -> Void,
        pause: @escaping @Sendable () async -> Void, polls: Int, grace: Int
    ) {
        self.write = write
        self.pause = pause
        self.polls = polls
        self.grace = grace
    }

    /// Decision 9.2: the real socket, read every 50 ms for up to 5 s.
    public static let live = InboxWire(
        write: UnixSocket.write, pause: { try? await Task.sleep(for: .milliseconds(50)) }, polls: 100, grace: 10
    )

    @TaskLocal public static var current = InboxWire.live
}

extension ClaudeCodeProvider {
    /// C5 with decision 9.2. A session with no inbox socket, or a dead one, gets the resume route of § Chat and references.
    /// Without hooks the provider offers no chat, so deliver is unsupported.
    func performDeliver(_ node: NodeID, text: String) async -> CommandResult {
        guard capabilities.contains(.chat) else { return .unsupported }
        guard let session = Nodes.sessionID(of: node) else { return .refused("Only a session takes a message.") }
        guard let socket = inboxSocket(of: session) else { return await performResume(node, prompt: text) }
        let wire = InboxWire.current
        let message = InboxMessage(id: UUID().uuidString.lowercased(), text: text)
        var watch = TranscriptWatch(file: sessionFile(session))
        do {
            try await wire.write(socket, message.lines(token: inboxToken(of: session)))
        } catch {
            guard UnixSocket.isDead(error) else { return .refused(String(describing: error)) }
            return await performResume(node, prompt: text)
        }
        return await watch.result(for: message, wire: wire) { sessionFile(session) }
    }

    /// Decision 9.20: the receiver's own token, which its SessionStart command hook reported.
    /// A session no command hook reported gets the placeholder that a default-mode session accepts.
    func inboxToken(of session: String) -> String {
        shared.owners.read { $0.tokens[session] } ?? InboxMessage.unknownToken
    }

    /// The inbox socket of a session: the one its hooks named, else the one its session file names.
    func inboxSocket(of session: String) -> String? {
        let manager = FileManager.default
        let known = shared.owners.read { index in index.sockets.filter { $0.value == session }.keys.sorted() }
        if let path = known.first(where: { manager.fileExists(atPath: $0) }) { return path }
        return SessionFileRecord.all(in: options.paths.sessionsFolder)
            .filter { $0.sessionId == session }
            .flatMap { $0.sockets(in: options.paths.socketFolders) }
            .first { manager.fileExists(atPath: $0) }
    }
}

/// The fields of `~/.claude/sessions/<pid>.json` that name a live session's inbox socket and folder.
struct SessionFileRecord: Decodable, Sendable {
    let sessionId: String
    let pid: Int32?
    let cwd: String?
    let messagingSocketPath: String?

    static func all(in folder: URL) -> [SessionFileRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SessionFileRecord.self, from: $0) }
        }
    }

    /// The socket the file names, then `<folder>/<pid>.sock` in each socket folder (decision 9.6).
    func sockets(in folders: [URL]) -> [String] {
        let named = messagingSocketPath.map { [$0] } ?? []
        return named + folders.compactMap { folder in pid.map { folder.appending(path: "\($0).sock").path } }
    }
}

/// The two lines `deliver` writes (fact 1): the auth line, then one message line with a msg_id Halo made.
struct InboxMessage: Sendable, Equatable {
    /// For a receiver whose token Halo never saw. A default-mode session accepts any token (decision 9.2),
    /// and this is the wrong token M0 measured. Halo's own hook token never leaves Halo this way.
    static let unknownToken = String(repeating: "0", count: 32)

    let id: String
    let text: String

    struct Auth: Encodable {
        let type = "auth"
        let token: String
    }

    struct Content: Encodable {
        let role = "user"
        let content: String
    }

    struct Line: Encodable {
        let msgV = 1
        let msgID: String
        let type = "user"
        let message: Content
        let priority = "next"

        enum CodingKeys: String, CodingKey {
            case msgV, msgID = "msg_id", type, message, priority
        }
    }

    /// Each line ends with a newline. A default-mode session accepts any token (decision 9.2).
    func lines(token: String) -> [Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let auth = (try? encoder.encode(Auth(token: token))) ?? Data()
        let line = (try? encoder.encode(Line(msgID: id, message: Content(content: text)))) ?? Data()
        return [auth + Data([Byte.newline]), line + Data([Byte.newline])]
    }
}

/// What the receiver's transcript says about one message (decision 9.2).
struct Receipt: Sendable, Equatable {
    let message: InboxMessage
    private(set) var queuedAt: Int?
    private(set) var dequeued = false
    private(set) var taken = false

    init(_ message: InboxMessage) {
        self.message = message
    }

    /// Reads one new line of the transcript, at the given read of the watch.
    mutating func read(_ line: Data, at poll: Int) {
        let keys = KeyScanner.scan(line, keys: ["type", "operation", "content", "attachment"])
        switch keys.string("type") {
        case "user": taken = taken || takes(TranscriptLine.parse(line))
        case "attachment": taken = taken || takes(attachment: keys.value("attachment"))
        case "queue-operation": queue(keys.string("operation"), content: keys.string("content"), at: poll)
        default: break
        }
    }

    /// done, held or refused, or nil while the watch goes on. `last` is the final read.
    func result(at poll: Int, last: Bool, grace: Int) -> CommandResult? {
        if taken { return .done }
        if dequeued { return last ? .done : nil }
        if let queuedAt, poll - queuedAt >= grace || last { return .held }
        return last ? .refused("no answer") : nil
    }

    /// A user line with origin.kind "peer" and this msg_id. A receiver that drops the msg_id is matched on the text.
    private func takes(_ line: TranscriptLine?) -> Bool {
        guard let line, line.isPeerMessage else { return false }
        return matches(line.origin, text: line.content.map(Self.text) ?? "")
    }

    /// A message the running turn took as a queued_command attachment.
    private func takes(attachment: JSONValue?) -> Bool {
        guard let attachment, attachment.text("type") == "queued_command" else { return false }
        return matches(attachment["origin"], text: attachment["prompt"]?.string ?? "")
    }

    private func matches(_ origin: JSONValue?, text: String) -> Bool {
        guard origin?.text("kind") == "peer" else { return false }
        if let id = origin?.text("msg_id") { return id == message.id }
        return text.contains(message.text)
    }

    private mutating func queue(_ operation: String?, content: String?, at poll: Int) {
        switch operation {
        case "enqueue" where queuedAt == nil && (content ?? "").contains(message.text): queuedAt = poll
        case "dequeue" where queuedAt != nil: dequeued = true
        case "remove" where queuedAt != nil && (content ?? "").contains(message.text): taken = true
        default: break
        }
    }

    /// The text of a message content: a string, or the text parts of an array.
    static func text(_ content: JSONValue) -> String {
        if let text = content.string { return text }
        return (content.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
    }
}

/// Reads the lines a transcript gains after the watch starts. A transcript that does not exist yet is
/// looked up again on each read, and read from its start once it appears.
struct TranscriptWatch {
    private var file: URL?
    private var offset: UInt64
    private var partial = Data()

    init(file: URL?) {
        self.file = file
        offset = file.flatMap(Self.size) ?? 0
    }

    mutating func result(for message: InboxMessage, wire: InboxWire, find: () -> URL?) async -> CommandResult {
        var receipt = Receipt(message)
        let polls = max(1, wire.polls)
        for poll in 1...polls {
            for line in newLines(find) { receipt.read(line, at: poll) }
            if let result = receipt.result(at: poll, last: poll == polls, grace: wire.grace) { return result }
            await wire.pause()
        }
        return .refused("no answer")
    }

    /// The complete lines written since the last read.
    mutating func newLines(_ find: () -> URL?) -> [Data] {
        if file == nil { file = find() }
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        let bytes = partial + data
        guard let end = bytes.lastIndex(of: Byte.newline) else {
            partial = bytes
            return []
        }
        partial = Data(bytes[bytes.index(after: end)...])
        return bytes[..<end].split(separator: Byte.newline).map { Data($0) }
    }

    static func size(_ url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value
    }
}

/// A client for an inbox socket. It connects, writes, and closes. The receiver sends no reply (fact 1).
public enum UnixSocket {
    public enum Failure: Error, CustomStringConvertible {
        case path(String), socket(Int32), connect(Int32), write(Int32)

        public var description: String {
            switch self {
            case .path(let path): "The socket path is too long: \(path)"
            case .socket(let code): "No socket: \(String(cString: strerror(code)))"
            case .connect(let code): "The session's inbox refused the connection: \(String(cString: strerror(code)))"
            case .write(let code): "The session's inbox closed early: \(String(cString: strerror(code)))"
            }
        }
    }

    static let timeout = timeval(tv_sec: 2, tv_usec: 0)

    /// No process listens on the socket file, such as one a crashed session left behind.
    static func isDead(_ error: any Error) -> Bool {
        guard case .connect(let code)? = error as? Failure else { return false }
        return code == ECONNREFUSED || code == ENOENT
    }

    public static func write(_ path: String, _ lines: [Data]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try send(path, lines.reduce(Data(), +)) })
            }
        }
    }

    static func send(_ path: String, _ data: Data) throws {
        let handle = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard handle >= 0 else { throw Failure.socket(errno) }
        defer { close(handle) }
        var on: Int32 = 1
        var limit = timeout
        setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(handle, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        try connect(handle, to: path)
        try writeAll(data, to: handle)
    }

    private static func connect(_ handle: Int32, to path: String) throws {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.path(path) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw Failure.connect(errno) }
    }

    private static func writeAll(_ data: Data, to handle: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(handle, bytes.baseAddress! + sent, bytes.count - sent)
                guard count > 0 else { throw Failure.write(errno) }
                sent += count
            }
        }
    }
}
