import Foundation
import HaloKit

/// What the timeline knows about its range: the events, the lanes with their segments and marks,
/// the message arcs, the rows of the event list, the usage strip and the counts.
public struct HistoryTape: Sendable {
    public var range: HistoryRange
    /// The moments the range covers.
    public var interval: DateInterval
    /// The span the axis draws.
    public var axis: DateInterval
    /// Every event of the range, oldest first.
    public var events: [Event] = []
    public var lanes: [Lane] = []
    public var arcs: [LaneArc] = []
    /// Oldest first.
    public var rows: [HistoryRow] = []
    public var usage = UsageTrack()
    public var counts = HistoryCounts()

    public init(range: HistoryRange, interval: DateInterval, axis: DateInterval) {
        self.range = range
        self.interval = interval
        self.axis = axis
    }

    /// What one tape is made from.
    public struct Input: Sendable {
        public var range: HistoryRange
        public var interval: DateInterval
        /// The World at the start of the interval.
        public var start: World
        /// The World at its end. Names and finishes read from it, so lanes match the graph.
        public var end: World?
        public var events: [Event] = []
        public var looks: any LookSource = ChartLooks()
        public var calendar = Calendar.current
        /// Advanced › Debug view of unknown events: the event list shows the events no chart reads.
        public var showsUnknown = false

        public init(range: HistoryRange, interval: DateInterval, start: World) {
            self.range = range
            self.interval = interval
            self.start = start
        }
    }

    /// The setting of the debug view of unknown events.
    public static let debugKey = "advanced.debugUnknown"

    /// A long range checks this often whether its read was cancelled.
    static let checkEvery = 1_024

    /// One pass of the reducer over the range. An event at the very start is already in the World at the start.
    public static func make(_ input: Input) -> HistoryTape {
        var recorder = TapeRecorder(input)
        let events = input.events.filter { $0.at > input.interval.start && $0.at <= input.interval.end }
        for (index, event) in events.enumerated() {
            if index % checkEvery == 0, Task.isCancelled { break }
            recorder.record(event)
        }
        let world = input.end ?? recorder.world
        let segments = recorder.segments(endingAt: input.interval.end)
        var tape = HistoryTape(range: input.range, interval: input.interval, axis: input.interval)
        tape.events = events.sorted { $0.at < $1.at }
        tape.rows = rows(recorder, world).sorted { $0.at < $1.at }
        tape.lanes = lanes(recorder, segments, world)
        let shown = Set(tape.lanes.map(\.id))
        tape.arcs = recorder.arcs.filter { shown.contains($0.from) && shown.contains($0.to) }
        tape.usage = recorder.usage.track
        tape.counts = counts(tape)
        tape.axis = input.range.axis(input.interval, firstEvent: firstActivity(tape), calendar: input.calendar)
        return tape
    }

    /// The sessions with something to draw, grouped by project in the order the projects first showed.
    private static func lanes(_ recorder: TapeRecorder, _ segments: [NodeID: [LaneSegment]], _ world: World) -> [Lane] {
        let projects = recorder.projectsByLane
        let ids = recorder.order.filter { segments[$0] != nil || recorder.marks[$0] != nil }
        var rank: [ProjectID: Int] = [:]
        for id in ids { if let project = projects[id], rank[project] == nil { rank[project] = rank.count } }
        let lanes = ids.map { id in
            Lane(
                id: id, name: world.nodes[id]?.name ?? recorder.names[id] ?? id.raw, finish: world.colors[id] ?? recorder.world.colors[id],
                project: projects[id] ?? ProjectID(""),
                segments: segments[id] ?? [], marks: recorder.marks[id] ?? []
            )
        }
        return lanes.enumerated().sorted { (rank[$0.element.project] ?? 0, $0.offset) < (rank[$1.element.project] ?? 0, $1.offset) }.map(\.element)
    }

    private static func rows(_ recorder: TapeRecorder, _ world: World) -> [HistoryRow] {
        let names = recorder.names
        func text(_ pieces: [Piece]) -> String {
            pieces.map { piece in
                switch piece {
                case .text(let words): words
                case .name(let id): world.nodes[id]?.name ?? names[id] ?? "a session"
                }
            }.joined()
        }
        return recorder.notes.map { note in
            HistoryRow(
                id: note.id, at: note.at, kind: note.kind, lane: note.lane, title: text(note.title), detail: text(note.detail),
                tone: tone(note.kind, world.colors[note.lane])
            )
        }
    }

    static func tone(_ kind: HistoryRow.Kind, _ finish: Finish?) -> HistoryRow.Tone {
        switch kind {
        case .needsYou: .needsYou
        case .failure, .refused: .error
        case .file: .paper
        case .message, .ran, .started: .finish(finish)
        case .unknown: .finish(nil)
        }
    }

    private static func counts(_ tape: HistoryTape) -> HistoryCounts {
        var counts = HistoryCounts()
        counts.sessions = tape.lanes.count
        counts.messages = tape.rows.filter { $0.kind == .message }.count
        counts.waits = tape.rows.filter { $0.kind == .needsYou }.count
        counts.errors = tape.rows.filter { HistoryFilter.errors.admits($0) }.count
        return counts
    }

    /// The first moment a session worked or waited, or the first row. A session idle since before the range counts later.
    private static func firstActivity(_ tape: HistoryTape) -> Date? {
        let busy = tape.lanes.flatMap(\.segments).filter { $0.look == .working || $0.look == .needsYou }.map(\.start)
        return (busy + tape.rows.prefix(1).map(\.at)).min()
    }

    // MARK: - Reading

    /// The rows a filter admits, at or before the moment, newest first.
    public func rows(before moment: Date, filter: HistoryFilter, limit: Int = HistoryMetrics.rowLimit) -> [HistoryRow] {
        let end = rows.partitioningIndex { $0.at > moment }
        return Array(rows[..<end].reversed().lazy.filter(filter.admits).prefix(limit))
    }

    /// The next row after the moment, or the one before it, that a test admits.
    public func row(from moment: Date, step: Int, where admits: (HistoryRow) -> Bool) -> HistoryRow? {
        if step > 0 { return rows.first { $0.at > moment && admits($0) } }
        return rows.last { $0.at < moment && admits($0) }
    }

    /// The events of the seconds before a moment, for the activity bars.
    public func events(within seconds: TimeInterval, before moment: Date) -> [Event] {
        let start = events.partitioningIndex { moment.timeIntervalSince($0.at) < seconds }
        let end = events.partitioningIndex { $0.at > moment }
        return start < end ? Array(events[start..<end]) : []
    }
}

extension Collection {
    /// The index of the first element that passes, for a collection where every passing element follows the failing ones.
    func partitioningIndex(where passes: (Element) -> Bool) -> Index {
        var low = startIndex
        var count = distance(from: startIndex, to: endIndex)
        while count > 0 {
            let half = count / 2
            let middle = index(low, offsetBy: half)
            if passes(self[middle]) {
                count = half
            } else {
                low = index(after: middle)
                count -= half + 1
            }
        }
        return low
    }
}
