import Foundation
import HaloKit
import HaloSystem
import XCTest

@testable import halo

/// Repository fixtures. This file is Tests/HaloCommandTests/Support.swift.
enum Fixture {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let token = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"

    static func url(_ path: String) -> URL {
        root.appending(path: "Fixtures/\(path)")
    }

    static func world(_ name: String) throws -> World {
        try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: url("worlds/\(name).json")))
    }

    static func fields(_ path: String) throws -> Fields {
        try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url(path))).object)
    }
}

/// A temporary home folder. Every path of the command points inside it, so no test touches this Mac's setup.
final class Sandbox {
    let root: URL
    let paths: Paths

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "h2f-\(UUID().uuidString.prefix(8))")
        paths = Paths(
            home: root,
            claudeSettings: root.appending(path: ".claude/settings.json"),
            managedSettings: root.appending(path: "managed/managed-settings.json"),
            dataFolder: root.appending(path: "data"),
            config: root.appending(path: "data/config.json"),
            socket: root.appending(path: "data/hub.sock"),
            socketFolders: [root.appending(path: "cc-socks")],
            claudeBinaries: [root.appending(path: "bin/claude")],
            apps: [root.appending(path: "Applications/Halo.app")],
            link: root.appending(path: ".local/bin/halo")
        )
        for folder in [".claude", "managed", "data", "bin", "Applications", ".local/bin"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func copy(_ fixture: String, to url: URL) throws {
        try Data(contentsOf: Fixture.url(fixture)).write(to: url)
    }

    func write(_ fields: Fields, to url: URL) throws {
        try JSONFile.write(fields, to: url)
    }

    func settings() throws -> Fields {
        try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: paths.claudeSettings)).object)
    }

    /// A claude command that exists. FakeSystem answers for it, so it never runs.
    func installClaude() throws {
        let binary = paths.claudeBinaries[0]
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    }

    /// A Halo.app with its Info.plist and one launch agent, as install.sh leaves it.
    func installApp(id: String = Uninstall.bundleID, at app: URL? = nil) throws -> URL {
        let app = app ?? paths.apps[0]
        let agents = app.appending(path: "Contents/Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "Halo"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: ["Label": "\(id).agent"], format: .xml, options: 0)
            .write(to: agents.appending(path: "\(id).agent.plist"))
        return app
    }
}

/// Lines the commands printed.
final class Captured: @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []

    var out: [String] { lock.withLock { outLines } }
    var err: [String] { lock.withLock { errLines } }

    var console: Console {
        Console(
            out: { [self] line in lock.withLock { outLines.append(line) } },
            err: { [self] line in lock.withLock { errLines.append(line) } }
        )
    }
}

/// Stands in for every program and probe. It records each run and starts nothing.
final class FakeSystem: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Run] = []
    var version = "2.1.348 (Claude Code)"
    var savedCommandStatus: Int32? = 0
    var probe: Probe? = Probe(status: 200, elapsed: .microseconds(800))
    let now = Date(timeIntervalSince1970: 1_797_445_000)

    var runs: [Run] { lock.withLock { recorded } }

    var system: System {
        System(
            run: { [self] run in answer(run) },
            probe: { [self] _ in probe },
            now: { [now] in now }
        )
    }

    private func answer(_ run: Run) -> RunResult? {
        lock.withLock { recorded.append(run) }
        switch run.arguments.first {
        case "--version": return RunResult(status: 0, output: version + "\n")
        case "-c": return savedCommandStatus.map { RunResult(status: $0, output: "") }
        default: return RunResult(status: 0, output: "")
        }
    }
}

/// A Hub with a fixed World. It records every intent.
final class StubHub: Hub, @unchecked Sendable {
    private let fixed: World
    private let lock = NSLock()
    private var sent: [Intent] = []
    private var surfaces: [SurfaceID] = []
    private var reports: [ProviderID: [Check]] = [:]

    init(world: World) {
        fixed = world
    }

    var intents: [Intent] { lock.withLock { sent } }

    /// The checks `health()` reports from now on.
    func report(_ checks: [ProviderID: [Check]]) {
        lock.withLock { reports = checks }
    }

    func health() async -> [ProviderID: [Check]] { lock.withLock { reports } }
    var from: [SurfaceID] { lock.withLock { surfaces } }

    func world() async -> World { fixed }
    func patches() -> AsyncStream<WorldPatch> { AsyncStream { _ in } }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        lock.withLock {
            sent.append(intent)
            surfaces.append(surface)
        }
        return .accepted
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { fixed }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
}

/// One command run in a sandbox.
final class Rig {
    let sandbox: Sandbox
    let captured = Captured()
    let fake = FakeSystem()
    /// The halo command that `halo link` links to. Nil: the command does not know where it runs from.
    var helper: URL?
    private var socket: HubSocket?

    init() throws {
        sandbox = try Sandbox()
    }

    deinit { socket?.stop() }

    var env: Environment {
        var paths = sandbox.paths
        paths.helper = helper
        return Environment(paths: paths, system: fake.system, console: captured.console)
    }

    /// Serves a test hub on the sandbox's hub.sock, the way the app serves its own.
    @discardableResult
    func serve(_ world: World) throws -> StubHub {
        let hub = StubHub(world: world)
        let socket = HubSocket(hub: hub, path: sandbox.paths.socket.path)
        try socket.start()
        self.socket = socket
        return hub
    }

    func run(_ arguments: String...) -> Int32 {
        Commands.run(arguments, env)
    }
}
