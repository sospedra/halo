import Darwin
import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// A small HTTP/1.1 client on a POSIX socket, so the measured time is the server's, not a client library's.
struct LocalHTTP {
    struct Reply {
        let status: Int
        let body: Data
    }

    enum Failure: Error { case socket, connect, closed }

    let port: UInt16

    func send(_ method: String, _ path: String, body: Data = Data()) throws -> Reply {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { throw Failure.socket }
        defer { close(socket) }
        try connect(socket)
        let head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try write(Data(head.utf8) + body, to: socket)
        return try read(socket)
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

    /// Reads one response: the head, then as many body bytes as Content-Length says.
    private func read(_ socket: Int32) throws -> Reply {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            if let reply = Self.parse(received) { return reply }
            let count = Darwin.read(socket, &buffer, buffer.count)
            guard count > 0 else { throw Failure.closed }
            received.append(contentsOf: buffer[0..<count])
        }
    }

    static func parse(_ data: Data) -> Reply? {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).lowercased()
        let lines = head.components(separatedBy: "\r\n")
        let status = lines.first.flatMap { Int($0.split(separator: " ").dropFirst().first ?? "") } ?? 0
        let length = lines.compactMap { line -> Int? in
            guard line.hasPrefix("content-length:") else { return nil }
            return Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        let body = data[end.upperBound...]
        return body.count >= length ? Reply(status: status, body: Data(body.prefix(length))) : nil
    }
}

/// A running ClaudeCodeProvider on temporary folders, with every event it emits.
final class ProviderHarness: @unchecked Sendable {
    let folder: URL
    let paths: ClaudePaths
    let provider: ClaudeCodeProvider
    let token = "0123456789abcdef0123456789abcdef"
    private let lock = NSLock()
    private var seen: [Event] = []
    private var consumer: Task<Void, Never>?

    /// The options a harness runs with.
    struct Setup {
        var port: UInt16 = 0
        var roster: @Sendable (URL) async -> Data? = { _ in nil }
        var now: @Sendable () -> Date = Date.init
        var folder: URL?               // reuse the folders of an earlier harness
        var claudeFolder = true        // create ~/.claude
        var binary = false             // create an executable claude command, never run: the roster is injected
        var offsets = false            // keep transcript offsets in a file
        var retired: [String] = []     // tokens a New token replaced
    }

    init(_ setup: Setup = Setup(), prepare: (ClaudePaths) throws -> Void = { _ in }) throws {
        signal(SIGPIPE, SIG_IGN)  // as the app does, so a closed pipe fails a write instead of the test process
        folder = setup.folder ?? FileManager.default.temporaryDirectory.appending(path: "halo-1c-\(UUID().uuidString)")
        let claude = folder.appending(path: ".claude")
        paths = ClaudePaths(
            claudeFolder: claude, settingsFile: claude.appending(path: "settings.json"),
            managedSettingsFile: folder.appending(path: "managed-settings.json"),
            projectsFolders: [claude.appending(path: "projects")], sessionsFolder: claude.appending(path: "sessions"),
            socketFolders: [folder.appending(path: "socks")], rosterFile: claude.appending(path: "daemon/roster.json"),
            binaries: [folder.appending(path: "bin/claude")],
            offsetsFile: setup.offsets ? folder.appending(path: "offsets.json") : nil
        )
        try Self.make(paths, setup)
        try prepare(paths)
        var options = ClaudeCodeOptions(paths: paths, port: setup.port, token: token, now: setup.now, roster: setup.roster)
        options.retiredTokens = setup.retired
        provider = ClaudeCodeProvider(options: options)
    }

    private static func make(_ paths: ClaudePaths, _ setup: Setup) throws {
        let manager = FileManager.default
        if setup.claudeFolder {
            try manager.createDirectory(at: paths.projectsFolders[0], withIntermediateDirectories: true)
            try manager.createDirectory(at: paths.sessionsFolder, withIntermediateDirectories: true)
        }
        guard setup.binary else { return }
        try manager.createDirectory(at: paths.binaries[0].deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: paths.binaries[0])
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.binaries[0].path)
    }

    /// A transcript file of a session in the folder of a project.
    func transcript(_ session: String, project: String = "-Users-dev-code-lantern") -> URL {
        paths.projectsFolders[0].appending(path: "\(project)/\(session).jsonl")
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    static func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.close()
    }

    deinit {
        guard keepFolder == false else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    var keepFolder = false

    var events: [Event] { lock.withLock { seen } }

    /// Starts the provider and waits until it reports its first scan done (decision 9.17).
    func start() async throws {
        begin()
        try await waitFor("the first scan") { events in events.contains { $0.kind == .lifecycle(.caughtUp) } }
    }

    /// Starts the provider without waiting for its first scan.
    func begin() {
        let stream = provider.events()
        consumer = Task { [weak self] in
            for await event in stream { self?.record(event) }
        }
    }

    private func record(_ event: Event) {
        lock.withLock { seen.append(event) }
    }

    func stop() async {
        consumer?.cancel()
        await consumer?.value
    }

    var http: LocalHTTP {
        LocalHTTP(port: provider.hookPort ?? 0)
    }

    func waitFor(_ what: String, timeout: Duration = .seconds(20), _ done: ([Event]) -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !done(events) {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func post(_ payload: Data) throws -> LocalHTTP.Reply {
        try http.send("POST", "/h/\(token)", body: payload)
    }

    /// Posts on a background thread, for a request the server holds.
    func postHeld(_ payload: Data) -> Task<LocalHTTP.Reply?, Never> {
        let http = http
        let path = "/h/\(token)"
        return Task.detached { try? http.send("POST", path, body: payload) }
    }
}
