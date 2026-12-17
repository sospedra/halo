#if HALO_BENCH
import Darwin
import Foundation

/// A small HTTP/1.1 client on a POSIX socket, one connection per request as Claude Code's hooks open them,
/// so a measured time is the server's and not a client library's.
struct HookClient: Sendable {
    enum Failure: Error { case socket, connect, closed }

    let port: UInt16
    let token: String

    /// The query of the SessionStart command hook. The PID is this process, so the provider watches a real one.
    static var commandQuery: String { "?pid=\(getpid())&sock=/tmp/cc-socks/\(getpid()).sock&tok=bench" }

    /// Posts a hook payload and returns the status of the reply.
    func post(_ body: Data, route: String = "h", query: String = "") throws -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { throw Failure.socket }
        defer { close(socket) }
        try connect(socket)
        let path = "/\(route)/\(token)\(query)"
        let head = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try write(Data(head.utf8) + body, to: socket)
        return try readStatus(socket)
    }

    /// Posts on its own thread, for a request the server holds until a decision.
    func postHeld(_ body: Data) -> Task<Int, Never> {
        let client = self
        return Task.detached { (try? client.post(body)) ?? 0 }
    }

    private func connect(_ socket: Int32) throws {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw Failure.connect }
        var on: Int32 = 1
        setsockopt(socket, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private func write(_ data: Data, to socket: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(socket, bytes.baseAddress! + sent, bytes.count - sent)
                guard count > 0 else { throw Failure.closed }
                sent += count
            }
        }
    }

    /// Reads until the server closes the connection, then returns the status code of the first line.
    private func readStatus(_ socket: Int32) throws -> Int {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(socket, &buffer, buffer.count)
            if count <= 0 { break }
            received.append(contentsOf: buffer[0..<count])
            if Self.complete(received) { break }
        }
        let line = String(decoding: received.prefix { $0 != 0x0D }, as: UTF8.self)
        guard let status = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { throw Failure.closed }
        return status
    }

    /// True once the head and as many body bytes as Content-Length says have arrived.
    private static func complete(_ data: Data) -> Bool {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return false }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).lowercased()
        let length = head.components(separatedBy: "\r\n").lazy.compactMap { line -> Int? in
            guard line.hasPrefix("content-length:") else { return nil }
            return Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        return data.count - end.upperBound >= length
    }
}

/// Hook payloads of a bench session, shaped like the ones Claude Code sent in M0 (Fixtures/0b/hooks).
struct HookPayloads {
    let session: String
    var folder = "/Users/dev/code/lantern"

    var transcript: String { "/Users/dev/.claude/projects/-Users-dev-code-lantern/\(session).jsonl" }

    func sessionStart() -> Data {
        encode(["hook_event_name": "SessionStart", "source": "startup"])
    }

    func preToolUse(_ call: Int) -> Data {
        encode(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": input(call), "tool_use_id": toolUse(call)])
    }

    func postToolUse(_ call: Int) -> Data {
        let response: [String: Any] = ["stdout": "made", "stderr": "", "interrupted": false, "isImage": false]
        return encode(["hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": input(call), "tool_use_id": toolUse(call), "tool_response": response])
    }

    func permissionRequest(_ call: Int) -> Data {
        encode(["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": input(call), "permission_suggestions": [] as [Any]])
    }

    private func toolUse(_ call: Int) -> String { "toolu_bench_\(session.suffix(4))_\(call)" }

    private func input(_ call: Int) -> [String: Any] {
        ["command": "touch probe-\(call).txt && echo made", "description": "Create probe-\(call).txt and print confirmation"]
    }

    private func encode(_ fields: [String: Any]) -> Data {
        let common: [String: Any] = [
            "session_id": session, "transcript_path": transcript, "cwd": folder, "permission_mode": "default",
            "prompt_id": "00000000-0000-4000-8000-\(session.suffix(12))", "model": "claude-haiku-5-5",
        ]
        return (try? JSONSerialization.data(withJSONObject: common.merging(fields) { _, new in new })) ?? Data()
    }
}
#endif
