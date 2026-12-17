import Darwin
import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// A hooked provider with one session, MERIDIAN, its session file and transcript, and an inbox socket file.
enum SessionRig {
    static let session = "31805965-778b-41b3-bf82-ce20a43537cf"
    static let pid: Int32 = 3081
    static let folder = "/Users/dev/code/meridian"
    static let node = NodeID("claude-code/session/\(session)")

    static func start(_ test: XCTestCase, socket: Bool = true) async throws -> ProviderHarness {
        let harness = try ProviderHarness(ProviderHarness.Setup(binary: true)) { paths in
            var record: [String: Any] = ["pid": Int(pid), "sessionId": session, "cwd": folder, "kind": "interactive"]
            if socket {
                let socketFile = paths.socketFolders[0].appending(path: "\(pid).sock")
                try ProviderHarness.write(Data(), to: socketFile)
                record["messagingSocketPath"] = socketFile.path
            }
            try ProviderHarness.write(try JSONSerialization.data(withJSONObject: record), to: paths.sessionsFolder.appending(path: "\(pid).json"))
        }
        let head = #"{"type":"user","uuid":"a1","cwd":"/Users/dev/code/meridian","message":{"role":"user","content":"hi"}}"#
        try ProviderHarness.write(Data((head + "\n").utf8), to: harness.transcript(session, project: "-Users-dev-code-meridian"))
        try await harness.start()
        test.addTeardownBlock { await harness.stop() }
        let steps = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(steps.first))
        try await harness.waitFor("chat") { _ in harness.provider.capabilities.contains(.chat) }
        return harness
    }
}

/// Finding 11: a socket file or a live PID was trusted as the session's own.
final class Review11Tests: XCTestCase {
    /// After a crash the socket file stays, and nothing listens on it. The message resumes the session instead.
    func test_review11_deadInboxSocketResumesTheSession() async throws {
        let harness = try await SessionRig.start(self)
        for code in [ECONNREFUSED, ENOENT] {
            let launcher = FakeLauncher()
            let wire = InboxWire(write: { _, _ in throw UnixSocket.Failure.connect(code) }, pause: {}, polls: 1, grace: 1)
            let result = await InboxWire.$current.withValue(wire) {
                await ClaudeRunner.$current.withValue(launcher.runner) {
                    await harness.provider.perform(.deliver(SessionRig.node, text: "Pick up where you left off."))
                }
            }
            XCTAssertEqual(result, .done, String(cString: strerror(code)))
            XCTAssertEqual(launcher.runs.map(\.arguments), [["--resume", SessionRig.session, "--bg", "Pick up where you left off."]])
        }
    }

    /// A live session that closes the connection early still refuses: resuming it would start a copy.
    func test_review11_liveInboxThatFailsStillRefuses() async throws {
        let harness = try await SessionRig.start(self)
        let launcher = FakeLauncher()
        let wire = InboxWire(write: { _, _ in throw UnixSocket.Failure.write(EPIPE) }, pause: {}, polls: 1, grace: 1)
        let result = await InboxWire.$current.withValue(wire) {
            await ClaudeRunner.$current.withValue(launcher.runner) {
                await harness.provider.perform(.deliver(SessionRig.node, text: "hello"))
            }
        }
        guard case .refused = result else { return XCTFail("expected refused, got \(result)") }
        XCTAssertEqual(launcher.runs.count, 0)
    }

    /// A stale `<pid>.sock` names a PID that another program took again. Only a claude process is the session.
    func test_review11_otherProgramOnASocketPIDIsNotTheSession() throws {
        let harness = try ProviderHarness { paths in
            let record: [String: Any] = ["pid": Int(SessionRig.pid), "sessionId": SessionRig.session, "cwd": SessionRig.folder]
            try ProviderHarness.write(try JSONSerialization.data(withJSONObject: record), to: paths.sessionsFolder.appending(path: "\(SessionRig.pid).json"))
            try ProviderHarness.write(Data(), to: paths.socketFolders[0].appending(path: "\(SessionRig.pid).sock"))
        }
        let sighting = { (command: String, arguments: [String]) in
            var process = ProcessSighting(pid: SessionRig.pid, command: command, change: .new)
            process.parent = 4000
            process.arguments = arguments
            return process
        }
        XCTAssertNil(harness.provider.owner(of: sighting("mdworker", ["/usr/libexec/mdworker"])))
        XCTAssertNil(harness.provider.owner(of: sighting("zsh", ["-zsh"])))
        XCTAssertEqual(harness.provider.owner(of: sighting("claude", ["claude", "--resume"])), SessionRig.node)
        XCTAssertEqual(harness.provider.owner(of: sighting("node", ["node", "/usr/local/bin/claude"])), SessionRig.node)
    }
}
