import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class MessageTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_797_445_000)
    static let text = "hello from lantern, no reply needed"
    static let sender = NodeID("claude-code/session/3400e8c9-69cb-4d2a-92d9-a4fda9c4d8fc")
    static let receiver = "31805965-0000-4000-8000-000000000001"

    func test_C3_sha1MatchesKnownDigests() {
        XCTAssertEqual(SHA1.hex(""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        XCTAssertEqual(SHA1.hex("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(SHA1.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"), "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
    }

    func test_C3_senderEndCarriesTheHashOfTheMessage() throws {
        var mapper = HookMapper()
        let named = try Fixture.hook("UserPromptSubmit").edited(["session_id": Self.receiver, "session_title": "meridian-r"])
        _ = mapper.map(named, at: start)
        let events = mapper.map(try Fixture.hook("PreToolUse-SendMessage"), at: start)
        XCTAssertEqual(events.compactMap(\.toolCall).first?.verb, .message)
        let sent = events.compactMap { event -> MessageEnd? in
            guard case .messageSent(let end) = event.kind else { return nil }
            return end
        }
        XCTAssertEqual(sent, [MessageEnd(hash: SHA1.hex(Self.text), summary: "Greeting to meridian-r, no reply needed",
                                         peer: NodeID("claude-code/session/\(Self.receiver)"))])
        let delivered = mapper.map(try Fixture.hook("PostToolUse-SendMessage"), at: start)
        XCTAssertEqual(delivered.map(\.kind.name), ["toolEnded"])
    }

    func test_C3_refusedSendBecomesMessageRefusedWithTheSameHash() throws {
        var mapper = HookMapper()
        _ = mapper.map(try Fixture.hook("PreToolUse-SendMessage"), at: start)
        let response: [String: Any] = ["success": false, "message": "Not sent: meridian-r holds messages for approval"]
        let refused = mapper.map(try Fixture.hook("PostToolUse-SendMessage").edited(["tool_response": response]), at: start)
        XCTAssertEqual(refused.map(\.kind.name), ["toolEnded", "messageRefused"])
        guard case .messageRefused(let end)? = refused.last?.kind else { return XCTFail("no refusal") }
        XCTAssertEqual(end.hash, SHA1.hex(Self.text))
    }

    /// The receiver end comes from the receiver's transcript and names the sender by its socket.
    func test_C3_receiverEndPairsWithTheSenderByHash() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let sender = try Fixture.hook("SessionStart").edited(["session_id": "3400e8c9-69cb-4d2a-92d9-a4fda9c4d8fc"])
        _ = try harness.http.send("POST", "/s/\(harness.token)?pid=99933&sock=/tmp/cc-socks/99933.sock", body: sender)
        _ = try harness.post(Fixture.hook("PreToolUse-SendMessage"))
        try await harness.waitFor("the sender end") { $0.contains { $0.kind.name == "messageSent" } }
        try ProviderHarness.write(Fixture.transcript("peer-message.jsonl"), to: harness.transcript(Self.receiver))
        try await harness.waitFor("the receiver end") { $0.contains { $0.kind.name == "messageReceived" } }
        let hash = SHA1.hex(Self.text)
        let sent = harness.events.filter { $0.kind == .messageSent(MessageEnd(hash: hash, summary: "Greeting to meridian-r, no reply needed")) }
        XCTAssertEqual(sent.map(\.subject), [Self.sender])
        let received = harness.events.compactMap { event -> (NodeID, MessageEnd)? in
            guard case .messageReceived(let end) = event.kind, end.hash == hash else { return nil }
            return (event.subject, end)
        }
        XCTAssertEqual(received.map(\.0), [NodeID("claude-code/session/\(Self.receiver)")])
        XCTAssertEqual(received.map(\.1.peer), [Self.sender])
        await harness.stop()
    }
}
