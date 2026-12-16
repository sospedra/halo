import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// A receiving session behind a fake inbox socket. It records the lines Halo writes, and appends to the
/// receiver's transcript the lines Claude Code wrote in M0 (fact 1, Fixtures/0b/transcripts/peer-message.jsonl).
final class FakeReceiver: @unchecked Sendable {
    enum Answer { case takes, queues, silent, refuses }
    struct Refusal: Error, CustomStringConvertible { var description: String { "connection refused" } }

    let transcript: URL
    private let lock = NSLock()
    private var answer = Answer.takes
    private var writes: [(socket: String, lines: [Data])] = []

    init(transcript: URL) {
        self.transcript = transcript
    }

    var wire: InboxWire {
        InboxWire(write: { socket, lines in try self.receive(socket, lines) }, pause: { await Task.yield() }, polls: 20, grace: 3)
    }

    func answer(_ next: Answer) {
        lock.withLock { answer = next }
    }

    var lastWrite: (socket: String, lines: [JSONValue])? {
        lock.withLock { writes.last.map { ($0.socket, $0.lines.compactMap(JSONValue.parse)) } }
    }

    private func receive(_ socket: String, _ lines: [Data]) throws {
        let answer = lock.withLock {
            writes.append((socket, lines))
            return self.answer
        }
        guard answer != .refuses else { throw Refusal() }
        let message = try XCTUnwrap(JSONValue.parse(lines[1]))
        let id = message["msg_id"]?.string ?? ""
        let text = message["message"]?["content"]?.string ?? ""
        try append(Self.lines(answer, id: id, text: text))
    }

    static func lines(_ answer: Answer, id: String, text: String) -> [[String: Any]] {
        let enqueue: [String: Any] = ["type": "queue-operation", "operation": "enqueue", "content": text]
        let dequeue: [String: Any] = ["type": "queue-operation", "operation": "dequeue"]
        let user: [String: Any] = [
            "type": "user", "uuid": UUID().uuidString, "isMeta": true, "turnOrigin": "peer",
            "origin": ["kind": "peer", "from": "unknown", "msg_id": id],
            "message": ["role": "user", "content": "Another Claude session sent a message:\n\(text)"],
        ]
        switch answer {
        case .takes: return [enqueue, dequeue, user]
        case .queues: return [enqueue]
        case .silent, .refuses: return []
        }
    }

    func append(_ objects: [[String: Any]]) throws {
        let data = try objects.map { try JSONSerialization.data(withJSONObject: $0) + Data("\n".utf8) }.reduce(Data(), +)
        try ProviderHarness.append(data, to: transcript)
    }
}

/// A launcher that records each run of the claude command and never starts one.
final class FakeLauncher: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ClaudeRun] = []
    var status: Int32 = 0

    var runner: ClaudeRunner {
        ClaudeRunner { run in
            self.lock.withLock { self.recorded.append(run) }
            return ClaudeRunResult(status: self.status, output: self.status == 0 ? "backgrounded · 03df745b" : "Error: no such session")
        }
    }

    var runs: [ClaudeRun] { lock.withLock { recorded } }
}

final class InboxTests: XCTestCase {
    /// Decision 9.20: the auth line carries the token the receiver's SessionStart command hook reported.
    func test_C5_authLineCarriesTheReceiverToken() async throws {
        let (harness, receiver) = try await rig()
        let socket = harness.paths.socketFolders[0].appending(path: "\(Self.pid).sock").path
        let start = try Fixture.hook("SessionStart").edited(["session_id": Self.session, "cwd": Self.folder])
        let query = "pid=\(Self.pid)&sock=\(socket)&tok=RECEIVERTOKEN"
        XCTAssertEqual(try harness.http.send("POST", "/s/\(harness.token)?\(query)", body: start).status, 204)
        let path = try XCTUnwrap(JSONValue.parse(start)?["transcript_path"]?.string)
        try await harness.waitFor("the receiver's start") { $0.contains { $0.kind == .measured(.transcript(path)) } }
        receiver.answer(.takes)
        let taken = await deliver("Reply with the word received.", harness, receiver)
        XCTAssertEqual(taken, .done)
        let write = try XCTUnwrap(receiver.lastWrite)
        XCTAssertEqual(write.lines[0]["type"]?.string, "auth")
        XCTAssertEqual(write.lines[0]["token"]?.string, "RECEIVERTOKEN")
    }

    static let session = "31805965-778b-41b3-bf82-ce20a43537cf"
    static let pid: Int32 = 3081
    static let folder = "/Users/dev/code/meridian"
    var node: NodeID { NodeID("claude-code/session/\(Self.session)") }

    /// A hooked provider on temporary folders, with the receiver's session file, inbox socket file and transcript.
    func rig(socket: Bool = true) async throws -> (ProviderHarness, FakeReceiver) {
        let harness = try ProviderHarness(ProviderHarness.Setup(binary: true)) { paths in
            let socketPath = paths.socketFolders[0].appending(path: "\(Self.pid).sock")
            var record: [String: Any] = ["pid": Self.pid, "sessionId": Self.session, "cwd": Self.folder, "kind": "interactive"]
            if socket {
                try ProviderHarness.write(Data(), to: socketPath)
                record["messagingSocketPath"] = socketPath.path
            }
            let file = paths.sessionsFolder.appending(path: "\(Self.pid).json")
            try ProviderHarness.write(try JSONSerialization.data(withJSONObject: record), to: file)
        }
        let transcript = harness.transcript(Self.session, project: "-Users-dev-code-meridian")
        let head = #"{"type":"user","uuid":"a1","cwd":"/Users/dev/code/meridian","message":{"role":"user","content":"hi"}}"#
        try ProviderHarness.write(Data((head + "\n").utf8), to: transcript)
        try await harness.start()
        addTeardownBlock { await harness.stop() }
        let steps = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(steps.first))
        try await harness.waitFor("chat") { _ in harness.provider.capabilities.contains(.chat) }
        return (harness, FakeReceiver(transcript: transcript))
    }

    func deliver(_ text: String, _ harness: ProviderHarness, _ receiver: FakeReceiver) async -> CommandResult {
        await InboxWire.$current.withValue(receiver.wire) {
            await harness.provider.perform(.deliver(node, text: text))
        }
    }

    func test_C5_deliverConfirmsFromReceiverTranscript() async throws {
        let (harness, receiver) = try await rig()

        receiver.answer(.takes)
        let taken = await deliver("Reply with the word received.", harness, receiver)
        XCTAssertEqual(taken, .done)
        let write = try XCTUnwrap(receiver.lastWrite)
        XCTAssertEqual(write.socket, harness.paths.socketFolders[0].appending(path: "3081.sock").path)
        XCTAssertEqual(write.lines.count, 2)
        XCTAssertEqual(write.lines[0]["type"]?.string, "auth")
        XCTAssertEqual(write.lines[0]["token"]?.string, String(repeating: "0", count: 32))
        XCTAssertEqual(write.lines[1]["msgV"]?.number, 1)
        XCTAssertEqual(write.lines[1]["type"]?.string, "user")
        XCTAssertEqual(write.lines[1]["message"]?["role"]?.string, "user")
        XCTAssertEqual(write.lines[1]["message"]?["content"]?.string, "Reply with the word received.")
        XCTAssertFalse((write.lines[1]["msg_id"]?.string ?? "").isEmpty)

        receiver.answer(.queues)
        let queued = await deliver("Reply with the word later.", harness, receiver)
        XCTAssertEqual(queued, .held)

        receiver.answer(.refuses)
        let refused = await deliver("Nobody listens.", harness, receiver)
        guard case .refused(let reason) = refused else { return XCTFail("expected refused, got \(refused)") }
        XCTAssertTrue(reason.contains("connection refused"))

        receiver.answer(.silent)
        let silent = await deliver("Anyone there?", harness, receiver)
        XCTAssertEqual(silent, .refused("no answer"))
    }

    func test_C5_anotherPeerMessageDoesNotConfirmThisOne() async throws {
        let (harness, receiver) = try await rig()
        let wire = InboxWire(
            write: { _, lines in
                let id = JSONValue.parse(lines[1])?["msg_id"]?.string ?? ""
                try receiver.append(FakeReceiver.lines(.takes, id: "not-" + id, text: "another message"))
            },
            pause: { await Task.yield() }, polls: 5, grace: 2
        )
        let result = await InboxWire.$current.withValue(wire) {
            await harness.provider.perform(.deliver(node, text: "Only this one."))
        }
        XCTAssertEqual(result, .refused("no answer"))
    }

    func test_C5_sessionWithoutSocketResumesWithTheText() async throws {
        let (harness, receiver) = try await rig(socket: false)
        let launcher = FakeLauncher()
        let result = await ClaudeRunner.$current.withValue(launcher.runner) {
            await deliver("Pick up where you left off.", harness, receiver)
        }
        XCTAssertEqual(result, .done)
        XCTAssertNil(receiver.lastWrite)
        let run = try XCTUnwrap(launcher.runs.first)
        XCTAssertEqual(run.arguments, ["--resume", Self.session, "--bg", "Pick up where you left off."])
        XCTAssertEqual(run.folder.path, Self.folder)
    }

    func test_R5_resumeRunsClaudeWithNoOtherFlag() async throws {
        let (harness, _) = try await rig()
        let launcher = FakeLauncher()
        let result = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.resume(node, prompt: "Continue."))
        }
        XCTAssertEqual(result, .done)
        XCTAssertEqual(launcher.runs.map(\.arguments), [["--resume", Self.session, "--bg", "Continue."]])
        XCTAssertEqual(launcher.runs.first?.binary, harness.paths.binaries[0])
        XCTAssertEqual(launcher.runs.first?.folder.path, Self.folder)

        launcher.status = 1
        let failed = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.resume(node, prompt: nil))
        }
        XCTAssertEqual(failed, .refused("Error: no such session"))
        XCTAssertEqual(launcher.runs.last?.arguments, ["--resume", Self.session, "--bg"])
    }

    func test_R5_resumeFindsTheFolderInTheTranscript() async throws {
        let (harness, _) = try await rig()
        try FileManager.default.removeItem(at: harness.paths.sessionsFolder.appending(path: "\(Self.pid).json"))
        let launcher = FakeLauncher()
        let result = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.resume(node, prompt: "Continue."))
        }
        XCTAssertEqual(result, .done)
        XCTAssertEqual(launcher.runs.first?.folder.path, Self.folder)
    }

    func test_R5_startRunsClaudeInTheProjectFolder() async throws {
        let (harness, _) = try await rig()
        let project = harness.folder.appending(path: "code/lantern")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let launcher = FakeLauncher()
        let started = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.start(ProjectID(project.path), prompt: "--help is not a flag here", name: "lantern-a"))
        }
        XCTAssertEqual(started, .done)
        XCTAssertEqual(launcher.runs.first?.arguments, ["--bg", "--name", "lantern-a", "--", "--help is not a flag here"])
        XCTAssertEqual(launcher.runs.first?.folder.path, project.path)

        let missing = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.start(ProjectID(harness.folder.appending(path: "nowhere").path), prompt: "hi", name: nil))
        }
        guard case .refused = missing else { return XCTFail("expected refused, got \(missing)") }
        XCTAssertEqual(launcher.runs.count, 1)
    }

    func test_C5_hooklessProviderDoesNotDeliver() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let result = await harness.provider.perform(.deliver(node, text: "hello"))
        XCTAssertEqual(result, .unsupported)
        await harness.stop()
    }

    func test_K14_interruptStaysUnsupported() async throws {
        let (harness, _) = try await rig()
        let result = await harness.provider.perform(.interrupt(node))
        XCTAssertEqual(result, .unsupported)
        XCTAssertFalse(harness.provider.capabilities.contains(.interrupt))
    }
}
