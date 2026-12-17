import Foundation
import HaloKit
import XCTest

@testable import halo

final class DoctorTests: XCTestCase {
    /// A sandbox where all three setup steps are applied and Halo runs.
    private func healthy(_ world: World? = nil) throws -> Rig {
        try served(world).rig
    }

    /// The healthy sandbox, with the hub it serves.
    private func served(_ world: World? = nil) throws -> (rig: Rig, hub: StubHub) {
        let rig = try Rig()
        let paths = rig.sandbox.paths
        try rig.sandbox.copy("2f/settings-applied.json", to: paths.claudeSettings)
        try rig.sandbox.copy("2f/config.json", to: paths.config)
        try rig.sandbox.installClaude()
        try FileManager.default.createDirectory(at: paths.socketFolders[0], withIntermediateDirectories: true)
        let hub = try rig.serve(try world ?? Fixture.world("busy"))
        return (rig, hub)
    }

    private func failures(_ rig: Rig) -> [String] {
        rig.captured.out.filter { $0.hasPrefix("fail ") }
    }

    func test_doctorPassesWhenEverythingIsInPlace() throws {
        let rig = try healthy()

        XCTAssertEqual(rig.run("doctor"), 0)
        XCTAssertEqual(failures(rig), [])
        XCTAssertEqual(rig.captured.out.last, "8 passed, 0 failed, 2 skipped.")
    }

    /// Decision 9.22: the recent hook, the notification permission and every provider check come over hub.sock.
    func test_doctorReportsTheFailingChecksOfTheHub() throws {
        let (rig, hub) = try served()
        hub.report([
            ProviderID("claude-code"): [
                Check(name: "hook server", passed: false, detail: "127.0.0.1:47811 is not bound", fix: "quit Halo, then run: halo"),
                Check(name: "recent hook", passed: false, detail: "no hook came within a minute", fix: "halo setup hooks"),
                Check(name: "hooks", passed: true, detail: "all entries in place"),
            ],
            ProviderID("halo"): [Check(name: "notification permission", passed: true, detail: "notifications are allowed")],
        ])

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  recent hook: no hook came within a minute. Fix: halo setup hooks",
            "fail  claude-code hook server: 127.0.0.1:47811 is not bound. Fix: quit Halo, then run: halo",
        ])
        XCTAssertTrue(rig.captured.out.contains("ok    notification permission: notifications are allowed"))
        XCTAssertTrue(rig.captured.out.contains("ok    claude-code hooks: all entries in place"))
        XCTAssertEqual(rig.captured.out.last, "10 passed, 2 failed, 0 skipped.")
    }

    func test_doctorFailsWhenAHookEntryIsRemoved() throws {
        let rig = try healthy()
        var settings = try rig.sandbox.settings()
        var hooks = try XCTUnwrap(settings["hooks"]?.object)
        let stop = try XCTUnwrap(hooks["Stop"]?.array)
        hooks["Stop"] = .array(stop.filter { group in group["hooks"]?.array?.first?["command"]?.string?.contains("/h/") != true })
        settings["hooks"] = .object(hooks)
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertNotEqual(rig.run("doctor"), 0)
        XCTAssertEqual(failures(rig), [
            "fail  hooks: 1 of 20 entries missing in ~/.claude/settings.json: Stop. Fix: halo setup hooks",
        ])
    }

    /// An older build wrote Halo's entries for its port. Doctor knows them by the token, names both ports,
    /// and says how they move.
    func test_doctorKnowsHalosEntriesOnAFormerPort() throws {
        let rig = try healthy()
        let file = rig.sandbox.paths.claudeSettings
        let applied = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        try Data(applied.replacingOccurrences(of: "127.0.0.1:4256/", with: "127.0.0.1:47600/").utf8).write(to: file)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  hooks: Halo's entries in ~/.claude/settings.json name port 47600, and Halo listens on port 4256. "
                + "Fix: quit Halo, then run: halo",
        ])
    }

    /// An older build wrote Halo's entries as HTTP hooks. Doctor knows them by the token, and says how they change.
    func test_doctorKnowsHalosEntriesOfAnOlderBuild() throws {
        let rig = try healthy()
        var settings = try rig.sandbox.settings()
        var hooks = try XCTUnwrap(settings["hooks"]?.object)
        let url = "http://127.0.0.1:4256/h/\(Fixture.token)"
        let former = JSONValue.object(["type": .string("http"), "url": .string(url), "timeout": .number(2)])
        hooks["Stop"] = .array([.object(["hooks": .array([former])])])
        settings["hooks"] = .object(hooks)
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  hooks: Halo's entries in ~/.claude/settings.json are those of an older build. Fix: quit Halo, then run: halo",
        ])
    }

    func test_doctorChangesNothing() throws {
        let rig = try healthy()
        let paths = rig.sandbox.paths
        let before = try [paths.claudeSettings, paths.config].map { try Data(contentsOf: $0) }

        XCTAssertEqual(rig.run("doctor"), 0)

        XCTAssertEqual(try [paths.claudeSettings, paths.config].map { try Data(contentsOf: $0) }, before)
        let programs = rig.fake.runs.map(\.program.path)
        XCTAssertEqual(programs, [paths.claudeBinaries[0].path, "/bin/sh"], "only claude --version and the saved status line command run")
    }

    func test_doctorFailsWhenHaloIsNotRunning() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertTrue(failures(rig).contains("fail  Halo: nothing answers on ~/data/hub.sock. Fix: halo"))
    }

    func test_doctorFailsOnAClaudeCodeOlderThanTheMinimum() throws {
        let rig = try healthy()
        rig.fake.version = "2.1.200 (Claude Code)"

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), ["fail  Claude Code: version 2.1.200 is older than 2.1.224. Fix: claude update"])
    }

    func test_doctorFailsWhenTheHookServerIsSlow() throws {
        let rig = try healthy()
        rig.fake.probe = Probe(status: 200, elapsed: .milliseconds(12))

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  hook server: 127.0.0.1:4256 answered in 12.0 ms, over 5 ms. Fix: quit Halo, then run: halo",
        ])
    }

    func test_doctorFailsWhenAnotherProgramHoldsThePort() throws {
        let rig = try healthy()
        rig.fake.probe = Probe(status: 404, elapsed: .milliseconds(1))

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig).count, 1)
        XCTAssertTrue(failures(rig)[0].hasPrefix("fail  hook server: 127.0.0.1:4256 answered 404"))
    }

    func test_doctorFailsWhenTheSavedStatusLineCommandFails() throws {
        let rig = try healthy()
        rig.fake.savedCommandStatus = 127

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  status line: the saved command exits with 127. Fix: run it by hand to see the error: /Users/dev/.claude/statusline.sh",
        ])
        let run = try XCTUnwrap(rig.fake.runs.first { $0.program.path == "/bin/sh" })
        XCTAssertEqual(run.arguments, ["-c", "/Users/dev/.claude/statusline.sh"])
    }

    func test_doctorFailsWhenTheStatusLineTapIsGone() throws {
        let rig = try healthy()
        var settings = try rig.sandbox.settings()
        settings["statusLine"] = nil
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  status line: ~/.claude/settings.json does not run halo statusline. Fix: halo setup statusLine",
        ])
    }

    func test_doctorSkipsAStepThePersonTurnedOff() throws {
        var world = try Fixture.world("busy")
        world.settings[ClaudeSetup.switchKey("statusLine")] = .bool(false)
        let rig = try healthy(world)
        var settings = try rig.sandbox.settings()
        settings["statusLine"] = nil
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("doctor"), 0)
        XCTAssertTrue(rig.captured.out.contains("skip  status line: the status line step is off in Halo's setup"))
    }

    func test_doctorFailsWhenAManagedPolicyBlocksUserHooks() throws {
        let rig = try healthy()
        try rig.sandbox.write(["allowManagedHooksOnly": .bool(true)], to: rig.sandbox.paths.managedSettings)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  hook policy: a managed policy allows only managed hooks. Fix: ask your admin to add Halo's hook block to ~/managed/managed-settings.json",
        ])
    }

    func test_doctorFlagsACrossSessionInboundValue() throws {
        let rig = try healthy()
        var settings = try rig.sandbox.settings()
        settings["crossSessionInbound"] = .string("allow")
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), [
            "fail  crossSessionInbound: set in ~/.claude/settings.json, so it may override the token proof. Fix: delete crossSessionInbound from ~/.claude/settings.json",
        ])
    }

    func test_doctorFailsWhenASocketFolderIsNotReadable() throws {
        let rig = try healthy()
        let folder = rig.sandbox.paths.socketFolders[0]
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertEqual(failures(rig), ["fail  socket folders: ~/cc-socks is not readable. Fix: chmod u+rx ~/cc-socks"])
    }

    func test_doctorFailsWhenSettingsDoNotParse() throws {
        let rig = try healthy()
        try Data("{ not json".utf8).write(to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("doctor"), 1)
        XCTAssertTrue(failures(rig).contains(
            "fail  hooks: ~/.claude/settings.json does not parse as a JSON object. Fix: correct the JSON in ~/.claude/settings.json"
        ))
    }

    // MARK: - The live probe and runner

    func test_healthProbeTimesTheHookServersAnswer() throws {
        let server = try LoopbackServer(reply: "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
        let probe = try XCTUnwrap(HealthProbe.get(HookAddress(port: server.port, token: Fixture.token)))

        XCTAssertEqual(probe.status, 200)
        XCTAssertLessThan(probe.elapsed, .seconds(1))
        XCTAssertEqual(server.request().components(separatedBy: "\r\n").first, "GET /h/\(Fixture.token) HTTP/1.1")
    }

    func test_healthProbeFindsNothingOnAClosedPort() throws {
        let port = try LoopbackServer(reply: "").port
        XCTAssertNil(HealthProbe.get(HookAddress(port: port, token: Fixture.token)))
    }

    func test_runnerReturnsTheStatusAndTheOutput() throws {
        let run = Run(program: URL(filePath: "/bin/sh"), arguments: ["-c", "cat; exit 3"], input: Data("{}".utf8))
        XCTAssertEqual(Runner.run(run), RunResult(status: 3, output: "{}"))
    }

    func test_runnerStopsAProgramPastItsTimeout() throws {
        let run = Run(program: URL(filePath: "/bin/sleep"), arguments: ["5"], timeout: 0.1)
        XCTAssertNil(Runner.run(run))
    }
}

/// A one-shot HTTP server on 127.0.0.1 with a free port. It answers one request with a fixed reply.
private final class LoopbackServer: @unchecked Sendable {
    let port: UInt16
    private let received = DispatchSemaphore(value: 0)
    private var text = ""

    init(reply: String) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = in_addr_t(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard bound else { throw POSIXError(.EADDRINUSE) }
        port = UInt16(bigEndian: address.sin_port)
        guard !reply.isEmpty else {
            close(listener)
            return
        }
        listen(listener, 1)
        Thread.detachNewThread { [self] in serve(listener, reply) }
    }

    func request() -> String {
        _ = received.wait(timeout: .now() + 2)
        return text
    }

    private func serve(_ listener: Int32, _ reply: String) {
        let client = accept(listener, nil, nil)
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(client, &buffer, buffer.count)
        text = String(decoding: buffer.prefix(max(0, count)), as: UTF8.self)
        received.signal()
        _ = Array(reply.utf8).withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
        close(client)
        close(listener)
    }
}
