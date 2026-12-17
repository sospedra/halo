import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Review finding 08: an answer from Halo ends the block when it reaches Claude Code, not at the next hook.
final class DecideReviewTests: XCTestCase {
    func unblocks(_ events: [Event]) -> Int { events.filter { $0.kind == .unblocked }.count }

    /// Allow on a long `swift test`: the session leaves Needs you at once, and the next hook unblocks nothing twice.
    func test_review08_decisionInHaloUnblocksTheSession() async throws {
        let asked = try await HeldRequest.open()
        let result = await asked.harness.provider.perform(.decide(asked.id, .allow(confirmed: true)))
        XCTAssertEqual(result, .done)
        try await asked.harness.waitFor("unblocked", timeout: .seconds(5)) { self.unblocks($0) == 1 }
        XCTAssertEqual(asked.harness.events.last { $0.kind == .unblocked }?.subject, asked.blocked)

        _ = try asked.harness.post(Fixture.hook("PostToolUse"))
        try await asked.harness.waitFor("toolEnded") { $0.contains { $0.kind.name == "toolEnded" } }
        XCTAssertEqual(unblocks(asked.harness.events), 1)
        await asked.harness.stop()
    }

    /// Pass hands the request to the agent's own dialog, so the agent stays blocked until its next hook.
    func test_review08_passKeepsTheSessionBlocked() async throws {
        let asked = try await HeldRequest.open()
        _ = await asked.harness.provider.perform(.decide(asked.id, .pass))
        _ = await asked.reply.value
        _ = try asked.harness.post(Fixture.hook("PostToolUse"))
        try await asked.harness.waitFor("toolEnded") { $0.contains { $0.kind.name == "toolEnded" } }
        let events = asked.harness.events
        XCTAssertEqual(unblocks(events), 1)
        let unblocked = try XCTUnwrap(events.first { $0.kind == .unblocked })
        let ended = try XCTUnwrap(events.first { $0.kind.name == "toolEnded" })
        XCTAssertEqual(source(of: unblocked), source(of: ended), "the PostToolUse hook unblocked it, not the pass")
        await asked.harness.stop()
    }

    /// The input an event came from: its id without the event kind.
    func source(of event: Event) -> Substring {
        event.id.raw.prefix { $0 != "/" }
    }
}

extension HeldRequest {
    /// The node the request blocked.
    var blocked: NodeID? {
        harness.events.first { $0.kind.name == "blocked" }?.subject
    }
}
