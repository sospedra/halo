import Darwin
import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// M7: a daemonized dev server shows as a listening node of its session within 1 s.
/// The real tracker reads the real process table, wired to the providers as the app wires it. No network.
/// Each wait ends on its condition, with a deadline far past the budget. The 1 s budget itself is measured in
/// release builds only (decision 21), where nothing else loads the Mac.
final class ServerNodeTests: ProcessFeedTestCase {
    static let deadline = Duration.seconds(15)
    static let budget = Duration.seconds(1)

    /// A copy of nc with an ad-hoc signature. macOS shows its environment, as it does for a dev server.
    private static let server = Result { () throws -> URL in
        let folder = FileManager.default.temporaryDirectory.appending(path: "halo-2c-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "nc")
        try FileManager.default.copyItem(atPath: "/usr/bin/nc", toPath: copy.path)
        try shell("/usr/bin/codesign", ["--force", "--sign", "-", copy.path])
        return copy
    }

    /// The environment Claude Code gives a Bash command: the session's inbox socket.
    let socket = "/tmp/cc-socks/42424.sock"

    func test_R7_daemonizedServerBecomesListeningNodeOfItsSession() async throws {
        let session = Processes.session
        let owner = SessionOwner(sockets: [socket: session])
        let registry = ProviderRegistry([owner])
        let tracker = DarwinProcessTracker { registry.owner(of: $0) != nil }
        defer { tracker.stop() }
        try await start(owner: owner, tracker: tracker)
        await feed(Processes.agent(session, pid: 42424))
        await Processes.world(of: runtime, within: Self.deadline) { $0.nodes[session] != nil }
        let port = freePort()
        let nc = try Self.server.get()

        let started = ContinuousClock.now
        let script = "\(nc.path) -l 127.0.0.1 \(port) </dev/null >/dev/null 2>&1 & echo $!"
        let pid = try XCTUnwrap(Int32(shell("/bin/sh", ["-c", script], environment: [SessionOwner.socketVariable: socket])))
        defer { kill(pid, SIGKILL) }
        let id = Processes.node(pid)
        let world = await Processes.world(of: runtime, within: Self.deadline) { Processes.look(id, in: $0) == .listening }
        let elapsed = ContinuousClock.now - started

        XCTAssertEqual(Processes.look(id, in: world), .listening, "no listening node")
        Self.assertWithinBudget(elapsed)
        XCTAssertEqual(world.nodes[id]?.owner, session)
        XCTAssertEqual(world.nodes[id]?.facts.ports, [port])
        XCTAssertEqual(world.nodes[id]?.name, "nc")
        XCTAssertNotNil(world.edges[EdgeID(from: session, to: id, kind: .owns)])

        kill(pid, SIGTERM)
        let ended = await Processes.world(of: runtime, within: Self.deadline) { $0.nodes[id]?.facts.exit != nil }
        XCTAssertEqual(Processes.look(id, in: ended), .exitedFailed)
        XCTAssertEqual(ended.nodes[id]?.facts.exit, 128 + SIGTERM)
    }

    /// M7's 1 s, from the shell's start to the listening node. A debug build under load proves the node, not the time.
    static func assertWithinBudget(_ elapsed: Duration) {
        #if !DEBUG
        XCTAssertLessThanOrEqual(elapsed, budget, "no listening node within 1 s")
        #endif
    }

    /// A process with no link to a session stays off the graph.
    func test_R7_serverOfNoSessionMakesNoNode() async throws {
        let owner = SessionOwner(sockets: [socket: Processes.session])
        let registry = ProviderRegistry([owner])
        let tracker = DarwinProcessTracker { registry.owner(of: $0) != nil }
        defer { tracker.stop() }
        try await start(owner: owner, tracker: tracker)
        await feed(Processes.agent(Processes.session, pid: 42424))
        try await Task.sleep(for: .milliseconds(700))
        let nc = try Self.server.get()

        let script = "\(nc.path) -l 127.0.0.1 \(freePort()) </dev/null >/dev/null 2>&1 & echo $!"
        let pid = try XCTUnwrap(Int32(shell("/bin/sh", ["-c", script], environment: [SessionOwner.socketVariable: "/tmp/cc-socks/1.sock"])))
        defer { kill(pid, SIGKILL) }
        let world = await Processes.world(of: runtime, within: .seconds(1)) { $0.nodes[Processes.node(pid)] != nil }
        XCTAssertNil(world.nodes[Processes.node(pid)])
    }
}

/// A port no process listens on right now, picked by the kernel.
func freePort() -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
            bind(descriptor, raw, length)
            return getsockname(descriptor, raw, &length)
        }
    }
    return UInt16(bigEndian: address.sin_port)
}

/// Runs a command to its end and returns what it printed.
@discardableResult
func shell(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
