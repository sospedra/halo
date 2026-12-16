import Foundation
import HaloKit

enum HubError: Error, Equatable {
    case notRunning                  // nothing listens on hub.sock
    case noAnswer                    // the hub took too long or closed
    case refused(String)             // the hub answered with an error
}

/// A client of hub.sock: one JSON object per line, the same form HubSocket in HaloSystem serves.
struct HubClient: Sendable {
    let path: String
    var timeout: Int = 5             // seconds to wait for a reply line

    /// The surface name of every intent the command sends.
    static let surface = SurfaceID(raw: "cli")

    func world() throws(HubError) -> World {
        let reply = try exchange(Request(op: "world"))
        guard let world = reply.world else { throw .refused(reply.error ?? "The hub sent no World.") }
        return world
    }

    /// Decision 9.22: each provider's checks, and the app's own under "halo".
    func health() throws(HubError) -> [ProviderID: [Check]] {
        let reply = try exchange(Request(op: "health"))
        guard let checks = reply.checks else { throw .refused(reply.error ?? "The hub sent no checks.") }
        return checks
    }

    func send(_ intent: Intent) throws(HubError) -> IntentResult {
        let reply = try exchange(Request(op: "intent", intent: intent, from: Self.surface))
        guard let result = reply.result else { throw .refused(reply.error ?? "The hub sent no result.") }
        return result
    }

    // MARK: - Wire

    private struct Request: Encodable {
        var op: String
        var intent: Intent?
        var from: SurfaceID?
    }

    private struct Reply: Decodable {
        var world: World?
        var result: IntentResult?
        var checks: [ProviderID: [Check]]?
        var error: String?
    }

    private func exchange(_ request: Request) throws(HubError) -> Reply {
        guard var line = try? HaloJSON.encoder().encode(request) else { throw .refused("The request does not encode.") }
        line.append(UInt8(ascii: "\n"))
        let socket = try LineSocket(path: path, timeout: timeout)
        defer { socket.disconnect() }
        try socket.send(line)
        let answer = try socket.readLine()
        guard let reply = try? HaloJSON.decoder().decode(Reply.self, from: answer) else {
            throw .refused("The hub sent a line that does not decode.")
        }
        return reply
    }
}

/// What a command prints when the hub does not answer.
enum HubCall {
    static func report(_ error: HubError, _ console: Console) -> Int32 {
        switch error {
        case .notRunning: console.err("Halo is not running. Start it with: halo")
        case .noAnswer: console.err("Halo did not answer on hub.sock. Restart it, then try again.")
        case .refused(let reason): console.err("Halo refused: \(reason)")
        }
        return 1
    }

    /// Sends one intent and prints the outcome. `done` is the line for an accepted intent.
    static func send(_ intent: Intent, _ env: Environment, done: String) -> Int32 {
        let result: IntentResult
        do { result = try env.hub.send(intent) } catch { return report(error, env.console) }
        switch result {
        case .accepted:
            env.console.out(done)
            return 0
        case .refused(let reason):
            env.console.err("Halo refused: \(reason)")
            return 1
        }
    }
}

/// A blocking Unix socket that writes bytes and reads one line.
private struct LineSocket {
    let descriptor: Int32

    init(path: String, timeout: Int) throws(HubError) {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw .notRunning }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes + [0]) }
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .notRunning }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(descriptor)
            throw .notRunning
        }
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    func send(_ data: Data) throws(HubError) {
        let sent = data.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        guard sent == data.count else { throw .noAnswer }
    }

    /// The bytes before the first newline. A World can be large, so it reads in chunks, up to 256 MB.
    func readLine() throws(HubError) -> Data {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while line.count < 1 << 28 {
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else { throw .noAnswer }
            let received = chunk.prefix(count)
            if let end = received.firstIndex(of: UInt8(ascii: "\n")) { return line + received[..<end] }
            line.append(contentsOf: received)
        }
        throw .noAnswer
    }

    func disconnect() {
        close(descriptor)
    }
}
