import Darwin
import Foundation

/// Halo's hook entries, as its hooks setup step writes them (decision 9.1): a curl command per event, which ends
/// with success while nothing listens, with a 2 s limit, 600 s for PermissionRequest, and the launch command
/// for SessionStart.
enum CanaryHooks {
    static let events = [
        "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Notification", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop", "TeammateIdle",
        "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    static func command(port: UInt16, token: String) -> String {
        "curl -s -m 1 --data-binary @- \"http://127.0.0.1:\(port)/s/\(token)"
            + "?pid=$PPID&sock=$CLAUDE_CODE_MESSAGING_SOCKET&tok=$CLAUDE_CODE_MESSAGING_TOKEN\" || true"
    }

    /// The `hooks` block, one matcher group per event.
    static func block(port: UInt16, token: String) -> [String: Any] {
        let url = "http://127.0.0.1:\(port)/h/\(token)"
        let group = { (entry: [String: Any]) -> [[String: Any]] in [["hooks": [entry]]] }
        let post = "curl -s -m 2 -o /dev/null -H 'Expect:' --data-binary @- \"\(url)\" || true"
        let ask = "curl -sf -m 600 -H 'Expect:' --data-binary @- \"\(url)\" || true"
        var block: [String: Any] = [:]
        for event in events { block[event] = group(["type": "command", "command": post, "timeout": 7]) }
        block["PermissionRequest"] = group(["type": "command", "command": ask, "timeout": 605])
        block["SessionStart"] = group(["type": "command", "async": true, "command": command(port: port, token: token)])
        return block
    }

    /// The project's `.claude/settings.json`: Halo's hooks and nothing else.
    static func settings(port: UInt16, token: String) -> Data {
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: ["hooks": block(port: port, token: token)], options: options)) ?? Data()
    }

    /// The reply of Halo's Allow button to a held PermissionRequest (C6).
    static let allow = Data(#"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#.utf8)
}

/// One HTTP request: its path, its query and its body.
struct CanaryRequest: Sendable {
    let path: String
    let query: [String: String]
    let body: Data

    /// The path and the query of the request line of `head`.
    static func target(_ head: String) -> (path: String, query: [String: String])? {
        let parts = head.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, let url = URLComponents(string: String(parts[1])) else { return nil }
        let pairs = (url.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        return (url.path, Dictionary(pairs) { first, _ in first })
    }

    static func header(_ name: String, in head: String) -> String? {
        head.components(separatedBy: "\r\n").dropFirst().lazy.compactMap { line -> String? in
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, pair[0].lowercased() == name else { return nil }
            return pair[1].trimmingCharacters(in: .whitespaces)
        }.first
    }

    var route: String {
        switch path.prefix(3) {
        case "/h/": "http"
        case "/s/": "command"
        default: "other"
        }
    }

    /// The line the recording keeps: when, through which door, the query and the payload.
    func recordLine(at date: Date) -> Data {
        let payload = (try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed])) ?? String(decoding: body, as: UTF8.self)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line: [String: Any] = ["at": formatter.string(from: date), "route": route, "query": query, "payload": payload]
        let data = (try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return data + Data("\n".utf8)
    }

    var isPermissionRequest: Bool {
        CanaryJSON.parse(body)?["hook_event_name"]?.string == "PermissionRequest"
    }
}

/// A small hook recorder on 127.0.0.1. It appends each request to the recording and answers 204, as Halo's
/// hook server does, except a PermissionRequest, which it allows, as Halo's Allow button does.
final class CanaryRecorder: @unchecked Sendable {
    private let output: FileHandle
    private let lock = NSLock()

    init(recording: URL) throws {
        FileManager.default.createFile(atPath: recording.path, contents: nil)
        output = try FileHandle(forWritingTo: recording)
        try output.seekToEnd()
    }

    /// Binds a free port, writes its number to `portFile`, and serves until the process ends.
    func run(portFile: URL) throws -> Never {
        let listener = try CanaryListener()
        try Data(String(listener.port).utf8).write(to: portFile, options: .atomic)
        while true {
            let client = accept(listener.handle, nil, nil)
            guard client >= 0 else { continue }
            DispatchQueue.global().async { self.serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        CanaryConnection.configure(client)
        guard let request = CanaryConnection.read(client) else { return }
        let line = request.recordLine(at: Date())
        lock.withLock { try? output.write(contentsOf: line) }
        let reply = request.isPermissionRequest
            ? CanaryConnection.reply(status: "200 OK", body: CanaryHooks.allow)
            : CanaryConnection.reply(status: "204 No Content", body: nil)
        try? CanarySocket.writeAll(reply, to: client)
    }
}

/// A listening TCP socket on 127.0.0.1 with a port the system picks.
struct CanaryListener {
    let handle: Int32
    let port: UInt16

    init() throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw CanarySocket.Failure.socket(errno) }
        var on: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(listener, raw, size) == 0 && listen(listener, 64) == 0 && getsockname(listener, raw, &size) == 0
            }
        }
        guard bound else {
            close(listener)
            throw CanarySocket.Failure.connect(errno)
        }
        handle = listener
        port = UInt16(bigEndian: address.sin_port)
    }
}

/// Reads one HTTP/1.1 request from a connection and writes its reply.
enum CanaryConnection {
    static let limit = 4 << 20

    static func configure(_ client: Int32) {
        var on: Int32 = 1
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    static func read(_ client: Int32) -> CanaryRequest? {
        var received = Data()
        let separator = Data("\r\n\r\n".utf8)
        while received.firstRange(of: separator) == nil {
            guard received.count < limit, let more = chunk(client) else { return nil }
            received.append(more)
        }
        guard let end = received.firstRange(of: separator) else { return nil }
        let head = String(decoding: received[..<end.lowerBound], as: UTF8.self)
        guard let target = CanaryRequest.target(head) else { return nil }
        if CanaryRequest.header("expect", in: head)?.lowercased() == "100-continue" {
            try? CanarySocket.writeAll(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), to: client)
        }
        let length = Int(CanaryRequest.header("content-length", in: head) ?? "") ?? 0
        let body = readBody(client, have: Data(received[end.upperBound...]), length: min(length, limit))
        return CanaryRequest(path: target.path, query: target.query, body: body)
    }

    private static func readBody(_ client: Int32, have: Data, length: Int) -> Data {
        var body = have
        while body.count < length, let more = chunk(client) { body.append(more) }
        return Data(body.prefix(length))
    }

    private static func chunk(_ client: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        let count = Darwin.read(client, &buffer, buffer.count)
        return count > 0 ? Data(buffer[0..<count]) : nil
    }

    static func reply(status: String, body: Data?) -> Data {
        let type = body == nil ? "" : "Content-Type: application/json\r\n"
        let head = "HTTP/1.1 \(status)\r\n\(type)Content-Length: \(body?.count ?? 0)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + (body ?? Data())
    }
}
