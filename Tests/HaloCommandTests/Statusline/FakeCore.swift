import Foundation

/// A stand-in for the core's hook server on 127.0.0.1. It records each request and answers 204,
/// or, as a black hole, accepts the connection and never answers.
final class FakeCore: @unchecked Sendable {
    struct Request: Equatable {
        var line: String
        var body: Data
        var at: Date
    }

    let port: UInt16
    private let listener: Int32
    private let answers: Bool
    private let lock = NSLock()
    private var received: [Request] = []
    private let arrived = DispatchSemaphore(value: 0)

    init(answers: Bool = true) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) } }
        guard bound == 0, listen(listener, 8) == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = size
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &length) } }
        port = UInt16(bigEndian: address.sin_port)
        self.listener = listener
        self.answers = answers
        let thread = Thread { [self] in serve() }
        thread.start()
    }

    deinit { close(listener) }

    var requests: [Request] { lock.withLock { received } }

    /// Waits for the next request, up to `seconds`.
    func waitForRequest(_ seconds: TimeInterval = 2) -> Bool {
        arrived.wait(timeout: .now() + seconds) == .success
    }

    private func serve() {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            guard let request = Self.read(client) else { close(client); continue }
            lock.withLock { received.append(request) }
            arrived.signal()
            guard answers else { continue }
            let reply = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
            _ = reply.withCString { write(client, $0, strlen($0)) }
            close(client)
        }
    }

    /// Reads the head and as many body bytes as Content-Length names.
    private static func read(_ client: Int32) -> Request? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(client, &buffer, buffer.count)
            guard count > 0 else { return nil }
            data.append(contentsOf: buffer[0..<count])
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { continue }
            let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
            let body = data[split.upperBound...]
            guard body.count >= length(head) else { continue }
            let line = head.components(separatedBy: "\r\n").first ?? ""
            return Request(line: line, body: Data(body.prefix(length(head))), at: Date())
        }
    }

    private static func length(_ head: String) -> Int {
        let field = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
        return Int(field?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
    }
}
