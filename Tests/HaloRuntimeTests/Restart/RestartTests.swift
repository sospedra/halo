import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// M5: the Mac restarts. The core reopens its log, catches up in silence, and every session comes back
/// dormant with its history. The provider's part, a first scan that reports each session gone, is R11's.
final class RestartTests: RuntimeTestCase {
    static let busyDay = URL(filePath: #filePath)
        .deletingLastPathComponent().appending(path: "../../../Fixtures/logs/busy-day.jsonl").standardized

    func test_R12_restartReturnsSessionsAsDormant() async throws {
        let day = try FixtureProvider.load(Self.busyDay)
        let first = try await started(parts(try SQLiteStore(at: file), reduce: HaloKit.reduce))
        for event in day { await first.feed(event) }
        let before = await first.world
        await first.stop()

        let sessions = before.nodes.values.filter { $0.kind == .session && ChartLooks().look(of: $0) != .gone }
        XCTAssertFalse(sessions.filter { ChartLooks().look(of: $0) != .dormant }.isEmpty, "the day ends with live sessions")
        let provider = FakeProvider("claude-code")
        let notifier = CountingNotifier()
        var restarted = parts(try SQLiteStore(at: file), reduce: HaloKit.reduce)
        restarted.providers = ProviderRegistry([provider])
        restarted.notifier = notifier
        restarted.newID = Counter(prefix: "after-restart-").next
        let second = try await started(restarted)
        let morning = try XCTUnwrap(day.last).at.addingTimeInterval(12 * 3600)
        for (index, session) in sessions.enumerated() {
            provider.outbox.yield(Event(id: EventID("reboot/vanished/\(index)"), at: morning, provider: provider.id, subject: session.id, kind: .vanished))
        }
        provider.outbox.yield(Event(id: EventID("reboot/caughtUp"), at: morning, provider: provider.id, subject: NodeID("halo/core"), kind: .lifecycle(.caughtUp)))
        try await waitUntilLive(second)

        let after = await second.world
        for session in sessions {
            XCTAssertEqual(after.nodes[session.id].map(ChartLooks().look(of:)), .dormant, session.name)
        }
        let hub = LocalHub(second)
        let range = DateInterval(start: try XCTUnwrap(day.first).at, end: morning)
        for session in sessions {
            let kept = Set(try await hub.events(in: range, about: session.id).map(\.id))
            let lived = Set(day.filter { $0.subject == session.id }.map(\.id))
            XCTAssertTrue(lived.isSubset(of: kept), "history of \(session.name)")
        }
        XCTAssertEqual(notifier.posts, 0, "a restart catches up in silence")
        await second.stop()
    }

    func waitUntilLive(_ runtime: Runtime) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while await runtime.world.core != "live" {
            guard ContinuousClock.now < deadline else { return XCTFail("the core never went live") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

final class CountingNotifier: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var posts: Int { lock.withLock { count } }

    func post(_ notice: Notice) async { lock.withLock { count += 1 } }
    func retract(_ id: NoticeID) async {}
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { $0.finish() } }
}
