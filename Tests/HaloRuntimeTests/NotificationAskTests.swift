import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// A notification center that keeps what it was asked, in order. No test posts a real notification.
final class LoggingCenter: NoticeCenter, @unchecked Sendable {
    let log = Inbox<String>()

    func authorize() async -> Bool {
        log.put("ask")
        return true
    }

    func status() async -> NoticeStatus { .unasked }
    func register(_ categories: [NoticeCategory]) async {}
    func add(_ request: NoticeRequest) async { log.put("post \(request.identifier)") }
    func remove(_ identifiers: [String]) async {}
    func listen(_ handler: @escaping @Sendable (NoticeResponse) -> Void) {}
}

/// Round 1, the gaps: Halo asks macOS for notifications at its first notice, never at launch.
final class NotificationAskTests: RuntimeTestCase {
    let session = NodeID("claude-code/session/s1")

    func claude(_ id: String, _ kind: EventKind, about subject: NodeID = NodeID("halo/core")) -> Event {
        Event(id: EventID(id), at: day0, provider: ProviderID("claude-code"), subject: subject, kind: kind)
    }

    func question(_ id: String) -> EventKind {
        .blocked(.question(ToolCall(id: ToolCallID(id), tool: "AskUserQuestion", verb: .other, summary: "Which branch?")))
    }

    func test_notificationsAreNotAskedAtLaunch() async throws {
        let center = LoggingCenter()
        let notifier = UserNotifier(center: center)
        var parts = parts(try journal(), reduce: HaloKit.reduce)
        parts.notifier = notifier
        let runtime = try await started(parts)
        await Processes.world(of: runtime) { $0.core == "live" }
        await notifier.playsSound(true)
        _ = await notifier.status()
        await runtime.feed(claude("owner", .agentNotifies(false)))
        await runtime.feed(claude("s1/appeared", .appeared(NodeSeed(kind: .session, project: Processes.lantern)), about: session))
        await runtime.feed(claude("s1/turn", .turnStarted(TurnStart(summary: "go")), about: session))
        let launched = await runtime.world
        XCTAssertEqual(launched.core, "live")
        XCTAssertEqual(launched.notices[ProviderID("claude-code")], "haloOwns", "Halo posts the notices of this agent")
        XCTAssertEqual(center.log.all, [], "a launch, and a session at work, ask macOS for nothing")

        await runtime.feed(claude("s1/question", question("q1"), about: session))
        let first = await logged(2, by: center)
        XCTAssertEqual(first.first, "ask", "the first notice asks macOS, before it posts")
        XCTAssertTrue(first.last?.hasPrefix("post ") ?? false, "\(first)")

        await runtime.feed(claude("s1/answered", .unblocked, about: session))
        await runtime.feed(claude("s1/question-2", question("q2"), about: session))
        let all = await logged(3, by: center)
        XCTAssertEqual(all.filter { $0 == "ask" }.count, 1, "a later notice does not ask again: \(all)")
        XCTAssertEqual(all.filter { $0.hasPrefix("post ") }.count, 2, "\(all)")
        await runtime.stop()
    }

    /// What the center was asked, once it holds `count` lines or two seconds passed.
    func logged(_ count: Int, by center: LoggingCenter) async -> [String] {
        let end = ContinuousClock.now + .seconds(2)
        while center.log.all.count < count, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        return center.log.all
    }
}
