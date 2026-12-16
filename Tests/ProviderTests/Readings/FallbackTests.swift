import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// C8 fallbacks: with no tap reading, context and cost come from transcript usage and the model table,
/// and lines from the Edit and Write calls that succeeded.
final class FallbackTests: XCTestCase {
    static let session = "5f2c0000-0000-4000-8000-0000000000e2"
    static let node = NodeID("claude-code/session/\(session)")
    static let at = Date(timeIntervalSince1970: 1_797_445_000)

    /// One assistant line with the usage the M0 status line fixture reports for its last message.
    static func assistant(_ index: Int, model: String = "claude-haiku-5-5") throws -> Data {
        let usage: [String: Any] = ["input_tokens": 2, "output_tokens": 179, "cache_read_input_tokens": 35_870, "cache_creation_input_tokens": 391]
        let message: [String: Any] = [
            "id": "msg_e2_\(index)", "type": "message", "role": "assistant", "model": model,
            "content": [["type": "text", "text": "done"]], "usage": usage,
        ]
        let line: [String: Any] = [
            "parentUuid": NSNull(), "isSidechain": false, "type": "assistant", "uuid": "uuid-e2-\(index)",
            "timestamp": String(format: "2026-12-16T18:00:%02d.000Z", index), "sessionId": session,
            "cwd": "/Users/dev/code/lantern", "message": message,
        ]
        return try JSONSerialization.data(withJSONObject: line) + Data([0x0A])
    }

    func estimates(_ events: [Event]) -> [(NodeID, Reading)] {
        events.compactMap { event in
            guard event.id.raw.contains("/estimate."), case .measured(let reading) = event.kind else { return nil }
            return (event.subject, reading)
        }
    }

    func last(_ events: [Event], _ name: String, on node: NodeID) -> Reading? {
        estimates(events).last { $0.0 == node && "\($0.1)".hasPrefix(name) }?.1
    }

    func event(_ kind: EventKind, on node: NodeID = node, id: String) -> Event {
        Event(id: EventID(id), at: Self.at, provider: ProviderID("claude-code"), subject: node, kind: kind)
    }

    func test_C8_fallbacksEstimateFromTranscriptUsage() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        try ProviderHarness.write(try Self.assistant(1) + Self.assistant(2), to: harness.transcript(Self.session))
        try await harness.waitFor("two messages") { events in
            events.filter { $0.id.raw.hasSuffix("measured.tokens") }.count == 2
        }
        await harness.stop()

        // The provider's own events, without any estimate it made itself.
        let provided = harness.events.filter { !$0.id.raw.contains("/estimate.") }
        var fallbacks = ReadingFallbacks()
        let passed = fallbacks.pass(provided)

        // Context: input and cache tokens of the last message over Haiku 5.5's window of 1,000,000.
        XCTAssertEqual(last(passed, "context", on: Self.node), .context(Double(2 + 35_870 + 391) / 1_000_000))
        // Cost: each message at 0.1, 0.5, 0.01 and 0.125 dollars per million tokens. The reducer adds them.
        let message = Decimal(string: "0.000497275")!
        let costs = estimates(passed).filter { $0.0 == Self.node && "\($0.1)".hasPrefix("estimatedCost") }.map(\.1)
        XCTAssertEqual(costs, [.estimatedCost(message), .estimatedCost(message)])
        XCTAssertEqual(passed.filter { !$0.id.raw.contains("/estimate.") }.map(\.id), provided.map(\.id))
    }

    func test_C8_tapReadingsStopTheEstimates() throws {
        var fallbacks = ReadingFallbacks()
        let tap = StatusTap.events(Data(#"{"session_id": "\#(Self.session)", "context_window": {"used_percentage": 9}, "cost": {"total_cost_usd": 1.5}}"#.utf8), at: Self.at)
        let usage = TokenCount(input: 10, output: 10, cacheRead: 100, cacheWrite: 0)

        let before = fallbacks.pass([event(.measured(.tokens(usage)), id: "m1"), event(.measured(.model("claude-opus-5-5")), id: "m1m")])
        let after = fallbacks.pass(tap + [event(.measured(.tokens(usage)), id: "m2")])

        XCTAssertEqual(estimates(before).count, 2, "context and cost before the tap")
        XCTAssertEqual(estimates(after).count, 0)
    }

    func test_C8_unknownModelGetsNoEstimate() {
        var fallbacks = ReadingFallbacks()
        let usage = TokenCount(input: 10, output: 10)

        let passed = fallbacks.pass([event(.measured(.tokens(usage)), id: "m1"), event(.measured(.model("some-other-model")), id: "m1m")])

        XCTAssertEqual(estimates(passed).count, 0)
    }

    func test_C8_subagentCostJoinsItsSession() {
        var fallbacks = ReadingFallbacks()
        let agent = NodeID("claude-code/subagent/a1")
        let seed = NodeSeed(kind: .subagent, project: ProjectID("/Users/dev/code/lantern"), owner: Self.node)
        let usage = TokenCount(input: 1_000_000, output: 0)

        let passed = fallbacks.pass([
            event(.appeared(seed), on: agent, id: "a"),
            event(.measured(.model("claude-sonnet-5-5")), on: agent, id: "m0"),
            event(.measured(.tokens(usage)), on: agent, id: "m1"),
        ])

        XCTAssertEqual(last(passed, "context", on: agent), .context(1))
        XCTAssertEqual(last(passed, "estimatedCost", on: Self.node), .estimatedCost(2))
        XCTAssertNil(last(passed, "estimatedCost", on: agent))
    }

    func test_C8_linesFallbackSumsTheWritesThatSucceeded() throws {
        var mapper = HookMapper()
        var fallbacks = ReadingFallbacks()
        let start = try Fixture.hook("SessionStart")
        let edit = ["tool_name": "Edit", "tool_use_id": "toolu_e1", "tool_input": ["file_path": "/Users/dev/code/lantern/a.md", "old_string": "a\nb", "new_string": "a\nb\nc"]] as [String: Any]
        let write = ["tool_name": "Write", "tool_use_id": "toolu_w1", "tool_input": ["file_path": "/Users/dev/code/lantern/b.md", "content": "x\ny\n"]] as [String: Any]
        let payloads = [
            start,
            try Fixture.edited(try Fixture.hook("PreToolUse"), edit), try Fixture.edited(try Fixture.hook("PostToolUse"), edit),
            try Fixture.edited(try Fixture.hook("PreToolUse"), write), try Fixture.edited(try Fixture.hook("PostToolUseFailure"), write),
        ]
        var events: [Event] = []
        for (index, payload) in payloads.enumerated() {
            events += mapper.map(payload, at: Self.at.addingTimeInterval(Double(index)), route: index == 0 ? .command(Launch()) : .http)
        }

        let passed = fallbacks.pass(events)

        let lantern = NodeID("claude-code/session/34ad9b6b-5874-4e57-9661-f3773dbdfe8e")
        XCTAssertEqual(estimates(passed).filter { $0.0 == lantern }.map(\.1), [.lines(LineChange(added: 3, removed: 2))])
    }
}
