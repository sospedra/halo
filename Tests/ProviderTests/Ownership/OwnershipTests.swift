import Darwin
import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// § Process ownership with decision 9.18: the socket file name, the environment, the parent chain, the process group.
final class OwnershipTests: XCTestCase {
    static let lantern = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
    static let session = NodeID("claude-code/session/\(lantern)")
    static let subagent = NodeID("claude-code/subagent/a19836570621268e9")
    static let claude: Int32 = 94488
    static let terminal: Int32 = 4000

    func sighting(_ pid: Int32, parent: Int32?, _ arguments: [String] = []) -> ProcessSighting {
        var sighting = ProcessSighting(pid: pid, command: arguments.first.map { URL(filePath: $0).lastPathComponent } ?? "", change: .new)
        sighting.parent = parent
        sighting.arguments = arguments
        return sighting
    }

    /// The same process, with the inbox socket that Claude Code exports to a Bash command.
    func exporting(_ socket: String, _ process: ProcessSighting) -> ProcessSighting {
        var sighting = process
        sighting.environment = ["CLAUDE_CODE_MESSAGING_SOCKET": socket]
        return sighting
    }

    /// The session file and the inbox socket file of a live claude process. Returns the socket path.
    @discardableResult
    func live(_ harness: ProviderHarness, pid: Int32 = claude) throws -> String {
        let record: [String: Any] = ["pid": Int(pid), "sessionId": Self.lantern, "cwd": "/Users/dev/code/lantern"]
        try ProviderHarness.write(JSONSerialization.data(withJSONObject: record), to: harness.paths.sessionsFolder.appending(path: "\(pid).json"))
        let socket = harness.paths.socketFolders[0].appending(path: "\(pid).sock")
        try ProviderHarness.write(Data(), to: socket)
        return socket.path
    }

    func test_R7_claudeProcessIsClaimedFromItsSocketFileName() throws {
        let harness = try ProviderHarness()
        try live(harness)
        let provider = harness.provider
        XCTAssertEqual(provider.owner(of: sighting(Self.claude, parent: Self.terminal, ["claude"])), Self.session)
        XCTAssertNil(provider.owner(of: sighting(Self.claude + 1, parent: Self.terminal, ["claude"])))
    }

    /// macOS hides the environment of its own binaries, such as zsh and make. Their parent chain reaches the session.
    func test_R7_parentChainClaimsChildrenWithNoEnvironment() throws {
        let harness = try ProviderHarness()
        try live(harness)
        let provider = harness.provider
        _ = provider.owner(of: sighting(Self.claude, parent: Self.terminal, ["claude"]))
        let shell = sighting(5001, parent: Self.claude, ["/bin/zsh", "-c", "eval 'make test'"])
        let make = sighting(5002, parent: 5001, ["/usr/bin/make", "test"])
        XCTAssertEqual(provider.owner(of: shell), Self.session)
        XCTAssertEqual(provider.owner(of: make), Self.session)
        XCTAssertNil(provider.owner(of: sighting(5003, parent: Self.terminal, ["/usr/bin/make"])))
    }

    /// § Process ownership 7: the shell of a subagent's Bash call, and every process under it, belong to that subagent.
    /// The session runs in a live process: the provider watches its PID, and a PID that is gone ends the session,
    /// with its open calls, at a moment the test does not control.
    func test_R7_processesUnderASubagentShellBelongToTheSubagent() async throws {
        let claude = try Self.liveProcess()
        defer { claude.terminate() }
        let pid = claude.processIdentifier
        let harness = try ProviderHarness()
        let socket = try live(harness, pid: pid)
        try await harness.start()
        _ = try harness.http.send("POST", "/s/\(harness.token)?pid=\(pid)&sock=\(socket)&tok=T", body: Fixture.hook("SessionStart"))
        _ = try harness.post(Fixture.hook("PreToolUse-subagent-Bash"))
        try await harness.waitFor("the subagent call") { $0.contains { $0.kind.name == "toolStarted" } }
        let provider = harness.provider

        XCTAssertEqual(provider.owner(of: sighting(pid, parent: Self.terminal, ["claude"])), Self.session)
        let shell = sighting(5001, parent: pid, ["/bin/zsh", "-c", "source ~/.zshrc; eval 'echo from-subagent'"])
        XCTAssertEqual(provider.owner(of: shell), Self.subagent)
        XCTAssertEqual(provider.owner(of: sighting(5002, parent: 5001, ["/bin/echo", "hello"])), Self.subagent)
        let server = exporting(socket, sighting(5003, parent: 5001, ["node", "server.js"]))
        XCTAssertEqual(provider.owner(of: server), Self.subagent)
        let other = sighting(5004, parent: pid, ["/bin/zsh", "-c", "eval 'swift build'"])
        XCTAssertEqual(provider.owner(of: other), Self.session)
        XCTAssertFalse(harness.events.contains { $0.kind == .vanished }, "the session stayed live")
        await harness.stop()
    }

    /// A process that lives until the test ends it, standing in for a running claude.
    static func liveProcess() throws -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sleep")
        process.arguments = ["600"]
        try process.run()
        return process
    }

    /// A shell starts a child in the background and exits. launchd adopts the child, which keeps the shell's group.
    func test_R7_orphanInTheProcessGroupOfAClaimedShellIsClaimed() throws {
        let harness = try ProviderHarness()
        let socket = try live(harness)
        let provider = harness.provider
        let shell = Process()
        let output = Pipe()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "sleep 5 </dev/null >/dev/null 2>&1 & echo $!; sleep 0.5"]
        shell.standardOutput = output
        try shell.run()
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let orphan = try XCTUnwrap(Int32(line.trimmingCharacters(in: .whitespacesAndNewlines)))
        defer { kill(orphan, SIGKILL) }

        XCTAssertEqual(provider.owner(of: exporting(socket, sighting(shell.processIdentifier, parent: getpid(), ["/bin/sh"]))), Self.session)
        shell.waitUntilExit()
        XCTAssertEqual(provider.owner(of: sighting(orphan, parent: 1, ["sleep", "5"])), Self.session)
        XCTAssertNil(provider.owner(of: sighting(getpid(), parent: 1, ["xctest"])))
        XCTAssertNil(provider.owner(of: sighting(orphan, parent: getpid(), ["sleep", "5"])))
    }

    /// A process that takes a PID again is a new process. It never inherits the owner of the one before it.
    func test_R7_reusedPIDForgetsItsOldOwner() throws {
        let harness = try ProviderHarness()
        let socket = try live(harness)
        let provider = harness.provider
        let server = exporting(socket, sighting(5001, parent: 1, ["node", "server.js"]))
        XCTAssertEqual(provider.owner(of: server), Self.session)
        XCTAssertEqual(provider.owner(of: sighting(5002, parent: 5001, ["/bin/sh"])), Self.session)
        XCTAssertNil(provider.owner(of: sighting(5001, parent: 300, ["mdworker"])))
        XCTAssertNil(provider.owner(of: sighting(5002, parent: 5001, ["/bin/sh"])))
    }
}
