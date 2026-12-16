import Foundation
import HaloKit

extension Runtime {
    /// Everything the runtime runs on. HaloApp builds it once. Tests build it with fakes.
    public struct Parts: Sendable {
        public var reduce: Reduce
        public var journal: any Journal
        public var scheduler: any Scheduler
        public var providers = ProviderRegistry([])
        public var notifier: any Notifier = QuietNotifier()
        public var terminals: [any TerminalBridge] = []
        /// The World before the first event ever stored.
        public var initial = World(at: .distantPast)
        /// How long a persisted event may wait in memory. Nil flushes only when asked, for tests.
        public var flushDelay: Duration? = .milliseconds(100)
        /// How long a quit waits for the answers of commands in flight. Chart 10 drains for 2 s.
        public var drainLimit: Duration = .seconds(2)
        /// The unique part of the ids of the events the runtime makes: intents, timers, answers, lifecycle.
        public var newID: @Sendable () -> String = { UUID().uuidString }
        /// The local calendar, for the time of the daily summary.
        public var calendar = Calendar.current

        public init(reduce: @escaping Reduce, journal: any Journal, scheduler: any Scheduler) {
            self.reduce = reduce
            self.journal = journal
            self.scheduler = scheduler
        }
    }
}

/// The notifier of a runtime that shows no notifications, such as a replay.
struct QuietNotifier: Notifier {
    func post(_ notice: Notice) async {}
    func retract(_ id: NoticeID) async {}
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { $0.finish() } }
}
