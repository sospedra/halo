#if HALO_BENCH
import Foundation
import HaloKit
import HaloRuntime
import HaloSystem

/// Thirty days of ten live sessions, as the store keeps them.
///
/// 1. Each session is live 8 hours a day. The sessions start their day 2 h 20 min apart, so the load is even.
/// 2. A working session makes 500 events an hour, the pace of the main M0 session: 38 hooks in 4.5 minutes.
///    A live session waits for its person about half the time, so it makes 250 events an hour on average.
/// 3. The events take their kinds and payloads from the busy day's session events, in turn. Ids and subjects
///    are as long as the provider's: a 40-digit hash with the kind, and a session UUID.
/// 4. Snapshots follow the store's retention: one every 5 minutes in the last 24 hours, one an hour before.
///    The newest is 5 minutes old, as after a crash just before the next one.
struct BusyMonth: Sendable {
    static let sessions = 10
    static let workingHours = 8.0
    static let eventsPerHour = 250.0
    static let slot: TimeInterval = 300
    static let day: TimeInterval = 86_400
    /// 28 slots, so each working day starts and ends on the edge of a slot.
    static let shift: TimeInterval = 8_400
    static var gap: TimeInterval { 3_600 / eventsPerHour }

    /// One event of one session: its working day and its number in that day.
    struct Beat {
        let session: Int
        let day: Int
        let number: Int
    }

    let end: Date
    let templates: [EventKind]
    let world: World

    var start: Date { end.addingTimeInterval(-30 * Self.day) }
    var slots: Int { Int(end.timeIntervalSince(start) / Self.slot) }

    /// The World of every snapshot: the busy day, then the month's first day.
    init(busyDay: [Event], end: Date) {
        self.end = end
        let templates = busyDay.filter { $0.subject.raw.hasPrefix("claude-code/session/") }.map(\.kind)
        let start = end.addingTimeInterval(-30 * Self.day)
        let firstDay = (0..<288).flatMap { Self.events(in: $0, of: start, templates: templates) }
        let day = replay(busyDay, onto: World(at: .distantPast), with: HaloKit.reduce)
        self.templates = templates
        world = replay(firstDay, onto: day, with: HaloKit.reduce)
    }

    /// Writes every slot's events, then its snapshot when the retention keeps one. Returns the events written.
    func write(into store: SQLiteStore) async throws -> Int {
        var written = 0
        for index in 0..<slots {
            let events = Self.events(in: index, of: start, templates: templates)
            try await store.append(events)
            written += events.count
            guard let moment = snapshotTime(after: index) else { continue }
            var snapshot = world
            snapshot.at = moment
            try await store.saveSnapshot(snapshot)
        }
        return written
    }

    /// The end of the slot, when the retention keeps a snapshot there. The last slot gets none.
    private func snapshotTime(after index: Int) -> Date? {
        guard index < slots - 1 else { return nil }
        let moment = start.addingTimeInterval(Double(index + 1) * Self.slot)
        let recent = end.timeIntervalSince(moment) < Self.day
        let onTheHour = (index + 1) % 12 == 0
        return recent || onTheHour ? moment : nil
    }

    /// The events of one 5-minute slot, in time order.
    static func events(in slot: Int, of start: Date, templates: [EventKind]) -> [Event] {
        let from = Double(slot) * Self.slot
        return (0..<sessions).flatMap { beats(of: $0, from: from) }
            .map { event($0, start: start, templates: templates) }
            .sorted { $0.at < $1.at }
    }

    /// The beats of a session inside the slot that starts `from` seconds after the month's start.
    private static func beats(of session: Int, from: TimeInterval) -> [Beat] {
        let local = from - Double(session) * shift
        let day = Int((local / Self.day).rounded(.down))
        let into = local - Double(day) * Self.day
        guard into < workingHours * 3_600 else { return [] }
        let first = Int((into / gap).rounded(.up))
        let last = Int(((into + slot) / gap).rounded(.up))
        return (first..<last).map { Beat(session: session, day: day, number: $0) }
    }

    private static func event(_ beat: Beat, start: Date, templates: [EventKind]) -> Event {
        let offset = Double(beat.day) * day + Double(beat.session) * shift + Double(beat.number) * gap
        let turn = beat.session * 7_919 + beat.day * 4_001 + beat.number
        let kind = templates[((turn % templates.count) + templates.count) % templates.count]
        let hash = String(format: "%08x%08x%08x%016x", beat.session, beat.day + 1_000, beat.number, turn.magnitude)
        return Event(
            id: EventID("hook:\(hash)/\(kind.name)"), at: start.addingTimeInterval(offset),
            provider: ProviderID("claude-code"), subject: subject(beat.session), kind: kind
        )
    }

    static func subject(_ session: Int) -> NodeID {
        NodeID(String(format: "claude-code/session/%08x-5e55-4000-8000-%012x", session, session * 7_919))
    }
}
#endif
