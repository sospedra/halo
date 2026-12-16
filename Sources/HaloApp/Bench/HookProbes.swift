#if HALO_BENCH
import Foundation
import HaloClaudeCode
import HaloKit

/// The hook server's budgets, on the real provider inside the real core, over loopback HTTP:
/// the answer to a hook, and a PermissionRequest's way to a posted notice.
@MainActor enum HookProbes {
    typealias Result = BenchProbe.Result

    static let sessions = 10

    static func run(_ context: BenchProbe.Context) async throws -> [Result] {
        let home = try BenchHome(context.work)
        let provider = home.provider()
        let notifier = RecordingNotifier()
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [provider], notifier: notifier)
        try await core.runtime.start()
        try await BenchHome.hook(provider, of: core)
        let client = HookClient(port: provider.hookPort ?? 0, token: BenchHome.token)
        let payloads = (0..<sessions).map { HookPayloads(session: String(format: "5e551017-0000-4000-8000-%012d", $0)) }
        for session in payloads {
            _ = try client.post(session.sessionStart(), route: "s", query: HookClient.commandQuery)
        }
        let answers = try answerTimes(client, payloads)
        let notices = try await noticeTimes(client, payloads, notifier)
        await core.runtime.stop()
        return [
            Result(name: "hook-answer", value: Measure.percentile(answers, 0.99), detail: "PreToolUse and PostToolUse, \(Measure.summary(answers))"),
            Result(name: "permission-notice", value: Measure.percentile(notices, 0.95), detail: "PermissionRequest to Notifier.post, \(Measure.summary(notices))"),
        ]
    }

    /// 2,200 tool calls across the sessions, each hook on its own connection. The first 200 warm up.
    private static func answerTimes(_ client: HookClient, _ payloads: [HookPayloads]) throws -> [Double] {
        var samples: [Double] = []
        for call in 0..<1_100 {
            let session = payloads[call % payloads.count]
            for body in [session.preToolUse(call), session.postToolUse(call)] {
                let start = ContinuousClock.now
                _ = try client.post(body)
                samples.append(Measure.milliseconds(ContinuousClock.now - start))
            }
        }
        return Array(samples.dropFirst(200))
    }

    /// Each round opens a tool call, sends its PermissionRequest, and times it until the notifier posts its notice.
    /// The PostToolUse that follows passes the held request, as when the person answers in the terminal.
    private static func noticeTimes(_ client: HookClient, _ payloads: [HookPayloads], _ notifier: RecordingNotifier) async throws -> [Double] {
        var samples: [Double] = []
        for round in 0..<50 {
            let call = 10_000 + round
            let session = payloads[round % payloads.count]
            _ = try client.post(session.preToolUse(call))
            let posted = notifier.count
            let start = ContinuousClock.now
            let held = client.postHeld(session.permissionRequest(call))
            try await Measure.wait(for: "the notice of request \(round)", limit: .seconds(5)) { notifier.count > posted }
            samples.append(Measure.milliseconds(notifier.postedAt(posted) - start))
            _ = try client.post(session.postToolUse(call))
            _ = await held.value
        }
        return samples
    }
}

/// A notifier that shows nothing and notes when each notice reached it.
final class RecordingNotifier: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var posted: [ContinuousClock.Instant] = []

    var count: Int { lock.withLock { posted.count } }

    func postedAt(_ index: Int) -> ContinuousClock.Instant {
        lock.withLock { posted[index] }
    }

    func post(_ notice: Notice) async {
        guard notice.permission != nil else { return }
        lock.withLock { posted.append(.now) }
    }

    func retract(_ id: NoticeID) async {}
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { _ in } }
}
#endif
