import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class CanaryTests: XCTestCase {
    /// A run made of the recorded fixtures: what the scripted session fires, in its order.
    static let run = [
        "SessionStart", "UserPromptSubmit", "PreToolUse-SendMessage", "PostToolUse-SendMessage", "PreToolUse",
        "PermissionRequest", "PostToolUse", "Stop", "SessionEnd",
    ]

    func payloads() throws -> [[String: Any]] {
        try Self.run.map { name in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.hook(name)) as? [String: Any], name)
        }
    }

    func findings(_ payloads: [[String: Any]]) throws -> [CanaryFinding] {
        let samples = try payloads.map { payload in
            try XCTUnwrap(CanaryJSON.parse(JSONSerialization.data(withJSONObject: payload)).flatMap(CanarySample.init))
        }
        let compare = CanaryCompare(fixtures: CanaryFixtures.samples(in: Fixture.measured))
        return compare.findings(for: samples, expecting: CanaryPlan.expected)
    }

    func test_canaryFlagsAChangedHookPayload() throws {
        let unchanged = try payloads()
        XCTAssertEqual(try findings(unchanged), [])

        var removed = unchanged
        removed[4]["tool_use_id"] = nil
        XCTAssertEqual(try findings(removed), [
            CanaryFinding(kind: .removedKey, subject: "PreToolUse(Bash)", detail: "tool_use_id", breaks: true),
        ])

        let renamed = unchanged.map { payload in
            var payload = payload
            if payload["hook_event_name"] as? String == "PostToolUse" { payload["hook_event_name"] = "PostToolCall" }
            return payload
        }
        let flagged = try findings(renamed)
        XCTAssertEqual(flagged.filter(\.breaks), [
            CanaryFinding(kind: .missingEvent, subject: "PostToolUse(SendMessage)", detail: "the session never sent it", breaks: true),
            CanaryFinding(kind: .missingEvent, subject: "PostToolUse(Bash)", detail: "the session never sent it", breaks: true),
        ])
        XCTAssertTrue(flagged.contains(
            CanaryFinding(kind: .newEvent, subject: "PostToolCall", detail: "Halo maps it to an unknown event", breaks: false)
        ))
    }

    /// A key Halo does not read is a note. A new type on a key Halo reads breaks the mapping.
    func test_canaryNotesAKeyHaloDoesNotRead() throws {
        var changed = try payloads()
        changed[6]["duration_ms"] = "slow"
        changed[6]["mood"] = "calm"
        changed[6]["tool_response"] = ["stdout": 7]
        let flagged = try findings(changed)
        let subject = "PostToolUse(Bash)"
        XCTAssertEqual(flagged.filter(\.breaks), [
            CanaryFinding(kind: .changedType, subject: subject, detail: "tool_response.stdout was string, is number", breaks: true),
        ])
        XCTAssertTrue(flagged.contains(
            CanaryFinding(kind: .changedType, subject: subject, detail: "duration_ms was number, is string", breaks: false)
        ))
        XCTAssertTrue(flagged.contains(CanaryFinding(kind: .addedKey, subject: subject, detail: "mood", breaks: false)))
        XCTAssertTrue(flagged.contains(CanaryFinding(kind: .removedKey, subject: subject, detail: "tool_response.stderr", breaks: false)))
    }

    /// The canary's project settings hold the entries Halo's hooks step writes, and nothing else.
    func test_canaryInstallsHalosOwnHookEntries() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = 47811
        let harness = try ProviderHarness(setup)
        let steps = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(steps.first { $0.id == "hooks" }))
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: harness.paths.settingsFile)) as? NSDictionary
        let canary = try JSONSerialization.jsonObject(with: CanaryHooks.settings(port: 47811, token: harness.token)) as? NSDictionary
        XCTAssertEqual(try XCTUnwrap(canary), try XCTUnwrap(written))
    }

    func test_canaryAllowsAsHalosAllowButton() {
        let halo = PermissionReply.body(.allow(confirmed: true), suggestion: nil).flatMap(JSONValue.parse)
        XCTAssertEqual(JSONValue.parse(CanaryHooks.allow), halo)
    }

    /// The canary writes the two lines Halo's deliver writes, for the same token and msg_id.
    func test_canaryWritesTheInboxLinesHaloWrites() async throws {
        let (harness, receiver) = try await receiverRig()
        receiver.answer(.takes)
        let result = await InboxWire.$current.withValue(receiver.wire) {
            await harness.provider.perform(.deliver(NodeID("claude-code/session/\(Self.session)"), text: "canary text"))
        }
        XCTAssertEqual(result, .done)
        let halo = try XCTUnwrap(receiver.lastWrite).lines
        let id = try XCTUnwrap(halo.last?["msg_id"]?.string)
        let token = try XCTUnwrap(halo.first?["token"]?.string)
        let canary = CanaryInboxMessage(id: id, text: "canary text").lines(token: token).compactMap(JSONValue.parse)
        XCTAssertEqual(canary, halo)
    }

    /// The canary reads a receipt as Inbox.swift does: a peer line with the msg_id is done, a queue line alone is held.
    func test_canaryReadsTheReceiverTranscriptLikeTheInbox() throws {
        let message = CanaryInboxMessage(id: "4f1c", text: "canary text")
        let read = { (lines: [[String: Any]]) throws -> CanaryReceipt in
            var receipt = CanaryReceipt(message)
            for line in lines { receipt.read(try XCTUnwrap(CanaryJSON.parse(JSONSerialization.data(withJSONObject: line)))) }
            return receipt
        }
        XCTAssertTrue(try read(FakeReceiver.lines(.takes, id: "4f1c", text: "canary text")).taken)
        XCTAssertFalse(try read(FakeReceiver.lines(.takes, id: "other", text: "other text")).taken)
        let held = try read(FakeReceiver.lines(.queues, id: "4f1c", text: "canary text"))
        XCTAssertEqual([held.queued, held.taken], [true, false])
    }

    // MARK: - Helpers

    static let session = "31805965-778b-41b3-bf82-ce20a43537cf"
    static let pid: Int32 = 3081

    /// A hooked provider that knows one receiving session by its session file and inbox socket file.
    func receiverRig() async throws -> (ProviderHarness, FakeReceiver) {
        let harness = try ProviderHarness(ProviderHarness.Setup(binary: true)) { paths in
            let socket = paths.socketFolders[0].appending(path: "\(Self.pid).sock")
            try ProviderHarness.write(Data(), to: socket)
            let record: [String: Any] = [
                "pid": Self.pid, "sessionId": Self.session, "cwd": "/Users/dev/code/meridian", "kind": "interactive",
                "messagingSocketPath": socket.path,
            ]
            try ProviderHarness.write(try JSONSerialization.data(withJSONObject: record), to: paths.sessionsFolder.appending(path: "\(Self.pid).json"))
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
}
