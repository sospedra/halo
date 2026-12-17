import Foundation
import HaloKit

/// Counts events per node in 10 s buckets, for the seven activity bars of a session.
struct ActivityMeter {
    private var times: [NodeID: [Date]] = [:]
    static let window = SessionGeometry.barSeconds * Double(SessionGeometry.barCount)

    /// Counts one event. A long list drops what is older than the seven bars, so a scene no window shows stays small.
    mutating func record(_ id: NodeID, at time: Date) {
        times[id, default: []].append(time)
        guard let count = times[id]?.count, count > Self.kept else { return }
        let cutoff = time.addingTimeInterval(-Self.window)
        times[id]?.removeAll { $0 <= cutoff }
    }

    static let kept = 128

    mutating func record(_ events: [Event]) {
        for event in events { record(event.subject, at: event.at) }
    }

    /// Drops what is older than the seven bars.
    mutating func prune(before now: Date) {
        let cutoff = now.addingTimeInterval(-Self.window)
        times = times.compactMapValues { list in
            let kept = list.filter { $0 > cutoff }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Seven values in 0...1, oldest first, newest on the right, scaled to the busiest bucket.
    /// The buckets end on whole bar periods of the clock, so the bars of a quiet session change once per
    /// period, not with every second that passes.
    func bars(_ id: NodeID, now: Date) -> [Double] {
        var counts = [Double](repeating: 0, count: SessionGeometry.barCount)
        let period = SessionGeometry.barSeconds
        let end = (now.timeIntervalSinceReferenceDate / period).rounded(.up) * period
        for time in times[id] ?? [] {
            let age = end - time.timeIntervalSinceReferenceDate
            guard age >= 0, age < Self.window else { continue }
            counts[SessionGeometry.barCount - 1 - Int(age / SessionGeometry.barSeconds)] += 1
        }
        let busiest = counts.max() ?? 0
        return busiest > 0 ? counts.map { $0 / busiest } : counts
    }
}
