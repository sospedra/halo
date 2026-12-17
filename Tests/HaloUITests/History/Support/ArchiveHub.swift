import Foundation
import HaloFixtures
import HaloKit
import HaloUI

/// A hub over a recorded log, with snapshots kept the way the store keeps them. `world(at:)` takes the newest
/// snapshot at or before the moment and replays the events after it through the reducer, as LocalHub does.
final class ArchiveHub: Hub, @unchecked Sendable {
    let events: [Event]
    let snapshots: [World]
    /// The World after the last event.
    let live: World
    private let lock = NSLock()
    private var pages: [NodeID: [TranscriptItem]] = [:]
    private var recorded: [Intent] = []
    private var reason: String?

    init(events: [Event], snapshots: [World], live: World) {
        self.events = events
        self.snapshots = snapshots
        self.live = live
    }

    /// The busy day of Fixtures/logs, with a snapshot at each 5-minute boundary of event time.
    static func busyDay() throws -> ArchiveHub {
        let events = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        var world = World(at: .distantPast)
        var snapshots: [World] = []
        for (index, event) in events.enumerated() {
            world = reduce(world, event).0
            let next = index + 1 < events.count ? events[index + 1].at : .distantFuture
            if bucket(event.at) != bucket(next) { snapshots.append(world) }
        }
        return ArchiveHub(events: events, snapshots: snapshots, live: world)
    }

    private static func bucket(_ date: Date) -> Int {
        Int(date.timeIntervalSinceReferenceDate / 300)
    }

    /// Rows of a transcript in time order. The hub serves them newest first, as the provider does (C4).
    func transcript(_ node: NodeID, rows: [TranscriptItem]) {
        lock.withLock { pages[node] = rows.reversed() }
    }

    var intents: [Intent] { lock.withLock { recorded } }

    /// The hub refuses every intent with this reason, until it is nil again.
    func refuse(_ reason: String?) {
        lock.withLock { self.reason = reason }
    }

    /// The same day with more events after it, such as sessions that stop.
    func adding(_ more: [Event]) -> ArchiveHub {
        ArchiveHub(events: events + more, snapshots: snapshots, live: more.reduce(live) { reduce($0, $1).0 })
    }

    // MARK: - Hub

    func world() async -> World { live }

    func patches() -> AsyncStream<WorldPatch> { AsyncStream { _ in } }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        let reason = lock.withLock {
            recorded.append(intent)
            return self.reason
        }
        return reason.map(IntentResult.refused) ?? .accepted
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        let newestFirst = lock.withLock { pages[node] ?? [] }
        guard let before = page.before else { return Array(newestFirst.prefix(page.limit)) }
        return Array(newestFirst.drop { $0.id != before }.dropFirst().prefix(page.limit))
    }

    func world(at moment: Date) async throws -> World {
        let index = Self.count(snapshots) { $0.at <= moment }
        let base = index > 0 ? snapshots[index - 1] : World(at: .distantPast)
        let start = Self.count(events) { $0.at <= base.at }
        let end = Self.count(events) { $0.at <= moment }
        guard start < end else { return base }
        return events[start..<end].reduce(base) { reduce($0, $1).0 }
    }

    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        let start = Self.count(events) { $0.at < range.start }
        let end = Self.count(events) { $0.at <= range.end }
        guard start < end else { return [] }
        return events[start..<end].filter { node == nil || $0.subject == node }
    }

    func health() async -> [ProviderID: [Check]] { [:] }

    /// How many leading elements pass, for a sorted array where every passing element comes first.
    static func count<T>(_ items: [T], while passes: (T) -> Bool) -> Int {
        var low = 0
        var high = items.count
        while low < high {
            let middle = (low + high) / 2
            if passes(items[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

extension Calendar {
    /// The calendar the tests read times with: Gregorian, UTC, English names.
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }
}
