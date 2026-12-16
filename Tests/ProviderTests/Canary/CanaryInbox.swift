import Darwin
import Foundation

/// The two lines `deliver` writes to an inbox socket (fact 1, decision 9.2), as Inbox.swift writes them:
/// the auth line with the receiver's token, then one message line with a msg_id the sender made.
struct CanaryInboxMessage: Sendable {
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

    func lines(token: String) -> [Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let auth = (try? encoder.encode(Auth(token: token))) ?? Data()
        let line = (try? encoder.encode(Line(msgID: id, message: Content(content: text)))) ?? Data()
        return [auth + Data("\n".utf8), line + Data("\n".utf8)]
    }
}

/// What the receiver's transcript says about the message, read the way Inbox.swift reads it.
struct CanaryReceipt: Sendable {
    let message: CanaryInboxMessage
    private(set) var taken = false
    private(set) var queued = false

    init(_ message: CanaryInboxMessage) {
        self.message = message
    }

    mutating func read(_ line: CanaryJSON) {
        switch line["type"]?.string {
        case "user": taken = taken || matches(line["origin"])
        case "attachment": taken = taken || takes(attachment: line["attachment"])
        case "queue-operation": queue(line["operation"]?.string, content: line["content"]?.string ?? "")
        default: break
        }
    }

    private func takes(attachment: CanaryJSON?) -> Bool {
        attachment?["type"]?.string == "queued_command" && matches(attachment?["origin"])
    }

    private func matches(_ origin: CanaryJSON?) -> Bool {
        guard origin?["kind"]?.string == "peer" else { return false }
        return origin?["msg_id"]?.string == message.id
    }

    private mutating func queue(_ operation: String?, content: String) {
        switch operation {
        case "enqueue" where content.contains(message.text): queued = true
        case "remove" where queued && content.contains(message.text): taken = true
        default: break
        }
    }
}

/// The outcome of one delivery: done, held or refused, as chart 11 names them.
struct CanaryDelivery: Codable, Sendable, Equatable {
    let result: String
    let detail: String
    let milliseconds: Int

    /// A delivery to an idle default-mode session must start a turn there. Held or refused breaks chat.
    var finding: CanaryFinding? {
        guard result != "done" else { return nil }
        return CanaryFinding(kind: .failedCheck, subject: "inbox delivery", detail: "\(result): \(detail)", breaks: true)
    }
}

/// Delivers one message to the inbox socket of a session this run started, then reads its transcript
/// every 50 ms for up to 5 s, as `InboxWire.live` does.
struct CanaryInbox: Sendable {
    let socket: String
    let token: String
    let transcript: URL

    func deliver(_ text: String) -> CanaryDelivery {
        let message = CanaryInboxMessage(id: UUID().uuidString.lowercased(), text: text)
        var tail = CanaryTail(file: transcript)
        let start = Date()
        do {
            try CanarySocket.send(socket, message.lines(token: token).reduce(Data(), +))
        } catch {
            return CanaryDelivery(result: "refused", detail: String(describing: error), milliseconds: 0)
        }
        var receipt = CanaryReceipt(message)
        for _ in 0..<100 {
            tail.newLines().forEach { receipt.read($0) }
            if receipt.taken { return CanaryDelivery(result: "done", detail: message.id, milliseconds: Self.since(start)) }
            usleep(50_000)
        }
        let result = receipt.queued ? "held" : "refused"
        return CanaryDelivery(result: result, detail: receipt.queued ? "queued, not taken" : "no answer", milliseconds: Self.since(start))
    }

    static func since(_ start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000).rounded())
    }
}

/// Reads the JSON lines a file gains after the tail starts.
struct CanaryTail {
    let file: URL
    private var offset: UInt64
    private var partial = Data()

    init(file: URL) {
        self.file = file
        offset = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0
    }

    mutating func newLines() -> [CanaryJSON] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        let bytes = partial + data
        let end = bytes.lastIndex(of: UInt8(ascii: "\n")).map { bytes.index(after: $0) } ?? bytes.startIndex
        partial = Data(bytes[end...])
        return CanaryLines.split(Data(bytes[..<end])).compactMap(CanaryJSON.parse)
    }
}

/// A client for an inbox socket: connect, write, close. The receiver sends no reply (fact 1).
enum CanarySocket {
    enum Failure: Error, CustomStringConvertible {
        case path, socket(Int32), connect(Int32), write(Int32)

        var description: String {
            switch self {
            case .path: "the socket path is too long"
            case .socket(let code): "no socket: \(String(cString: strerror(code)))"
            case .connect(let code): "connect: \(String(cString: strerror(code)))"
            case .write(let code): "write: \(String(cString: strerror(code)))"
            }
        }
    }

    static func send(_ path: String, _ data: Data) throws {
        let handle = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard handle >= 0 else { throw Failure.socket(errno) }
        defer { close(handle) }
        var on: Int32 = 1
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(handle, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        try connect(handle, to: path)
        try writeAll(data, to: handle)
    }

    private static func connect(_ handle: Int32, to path: String) throws {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.path }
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

    static func writeAll(_ data: Data, to handle: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(handle, base + sent, bytes.count - sent)
                guard count > 0 else { throw Failure.write(errno) }
                sent += count
            }
        }
    }
}
