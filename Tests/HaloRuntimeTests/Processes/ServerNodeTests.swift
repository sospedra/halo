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
    private static let server = Result { try signedCopy(of: "/usr/bin/nc") }
    /// A copy of sleep, for a job that lives a set time and whose environment macOS shows.
    private static let sleeper = Result { try signedCopy(of: "/bin/sleep") }

    private static func signedCopy(of path: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "halo-2c-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: URL(filePath: path).lastPathComponent)
        try FileManager.default.copyItem(atPath: path, toPath: copy.path)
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
        let ended = await Processes.world(of: runtime, within: Self.deadline) { $0.nodes[id] == nil }
        XCTAssertNil(ended.nodes[id], "a server that a signal ended stayed")
        XCTAssertNil(ended.edges[EdgeID(from: session, to: id, kind: .owns)])
    }

    /// The real tracker, wired to a session that owns every process with its inbox socket in the environment.
    func startTracking(showsAfter delay: Duration = DarwinProcessTracker.showsAfter) async throws -> DarwinProcessTracker {
        let owner = SessionOwner(sockets: [socket: Processes.session])
        let registry = ProviderRegistry([owner])
        let tracker = DarwinProcessTracker(showsAfter: delay) { registry.owner(of: $0) != nil }
        try await start(owner: owner, tracker: tracker)
        await feed(Processes.agent(Processes.session, pid: 42424))
        await Processes.world(of: runtime, within: Self.deadline) { $0.nodes[Processes.session] != nil }
        try await Task.sleep(for: .milliseconds(700))
        return tracker
    }

    func processNodes(_ world: World) -> [Node] {
        world.nodes.values.filter { $0.kind == .process }
    }

    /// Starts a command of the session in the background of a shell that exits at once, as a daemonized job. Returns its PID.
    func daemonize(_ command: String) throws -> Int32 {
        let script = "\(command) </dev/null >/dev/null 2>&1 & echo $!"
        return try XCTUnwrap(Int32(shell("/bin/sh", ["-c", script], environment: [SessionOwner.socketVariable: socket])))
    }

    /// A job of the session that lives 300 ms, as a hook or a status line run does: no node at any moment,
    /// and no event in the store. A job that lives on does become a node, so the first one was seen and held back.
    func test_shortLivedProcessLeavesNoNode() async throws {
        let tracker = try await startTracking()
        defer { tracker.stop() }
        let sleeper = try Self.sleeper.get()
        let seen = PatchLog(runtime.patches())

        _ = try daemonize("\(sleeper.path) 0.3")
        try await Task.sleep(for: .seconds(3))
        let quiet = await runtime.world
        XCTAssertEqual(processNodes(quiet), [], "a process that lived 300 ms became a node")
        let patched = await seen.nodes.filter { $0.kind == .process }
        XCTAssertEqual(patched, [], "a patch showed a process that lived 300 ms")
        await runtime.flush()
        let stored = try await runtime.parts.journal.events(after: nil, limit: .max)
        XCTAssertEqual(stored.filter { $0.provider == ProcessFeed.provider }, [], "the short process left an event")

        let pid = try daemonize("\(sleeper.path) 30")
        defer { kill(pid, SIGKILL) }
        let id = Processes.node(pid)
        let shown = await Processes.world(of: runtime, within: Self.deadline) { $0.nodes[id] != nil }
        XCTAssertEqual(shown.nodes[id]?.owner, Processes.session, "a job that lives on did not become a node")
    }

    /// The tracker here shows nothing for an hour, so only the port can show the server.
    func test_listeningProcessShowsAtOnce() async throws {
        let tracker = try await startTracking(showsAfter: .seconds(3_600))
        defer { tracker.stop() }
        let port = freePort()
        let nc = try Self.server.get()

        let pid = try daemonize("\(nc.path) -l 127.0.0.1 \(port)")
        defer { kill(pid, SIGKILL) }
        let id = Processes.node(pid)
        let world = await Processes.world(of: runtime, within: Self.deadline) { Processes.look(id, in: $0) == .listening }

        XCTAssertEqual(Processes.look(id, in: world), .listening, "a process that listens did not show")
        XCTAssertEqual(world.nodes[id]?.facts.ports, [port])
        XCTAssertEqual(world.nodes[id]?.owner, Processes.session)
        XCTAssertEqual(processNodes(world).map(\.id), [id], "the shell that started it showed too")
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

/// Every node that the patches of a runtime named.
actor PatchLog {
    private(set) var nodes: [Node] = []

    init(_ patches: AsyncStream<WorldPatch>) {
        Task { await self.read(patches) }
    }

    private func read(_ patches: AsyncStream<WorldPatch>) async {
        for await patch in patches { nodes += patch.nodes }
    }
}
