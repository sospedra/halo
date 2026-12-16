import Foundation
import HaloKit

/// One lane of the timeline: a session in its finish, its state as segments, and its marks.
public struct Lane: Identifiable, Sendable, Equatable {
    public let id: NodeID
    public var name: String
    public var finish: Finish?
    public var project: ProjectID
    public var segments: [LaneSegment]
    public var marks: [LaneMark]
}

/// A stretch of one look. The session chart publishes the look, so a segment starts where the chart moved.
public struct LaneSegment: Sendable, Equatable {
    public enum Look: Sendable, Equatable { case working, idle, needsYou, sleeping }

    public var start: Date
    public var end: Date
    public var look: Look

    /// The lane look of a published node look. A dormant or ended session draws nothing.
    static func look(_ look: NodeLook) -> Look? {
        switch look {
        case .thinking, .tool: .working
        case .idle: .idle
        case .needsYou: .needsYou
        case .sleeping: .sleeping
        default: nil
        }
    }
}

/// A moment on a lane: a written file draws as a paper mark, an error as a red mark.
public struct LaneMark: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case file, error }

    public var at: Date
    public var kind: Kind
}

/// A message between two lanes. A refused one draws dashed in red.
public struct LaneArc: Sendable, Equatable {
    public var at: Date
    public var from: NodeID
    public var to: NodeID
    public var hash: String
    public var refused: Bool
}

/// One row of the event list.
public struct HistoryRow: Identifiable, Sendable, Equatable {
    /// `unknown` is an event no chart reads, listed only by Advanced › Debug view of unknown events.
    public enum Kind: Sendable, Equatable { case message, refused, needsYou, failure, file, ran, started, unknown }
    public enum Tone: Sendable, Equatable { case finish(Finish?), needsYou, error, paper }

    public let id: EventID
    public var at: Date
    public var kind: Kind
    /// The session whose lane the row belongs to.
    public var lane: NodeID
    public var title: String
    public var detail: String
    public var tone: Tone

    /// A wait or an error: ⇧← and ⇧→ jump between these.
    public var isWaitOrError: Bool {
        switch kind {
        case .needsYou, .failure, .refused: true
        default: false
        }
    }
}

/// The five filters of the event list.
public enum HistoryFilter: String, Sendable, CaseIterable, Identifiable {
    case all, needsYou, errors, messages, files

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .needsYou: "Needs you"
        case .errors: "Errors"
        case .messages: "Messages"
        case .files: "Files"
        }
    }

    public func admits(_ row: HistoryRow) -> Bool {
        switch self {
        case .all: true
        case .needsYou: row.kind == .needsYou
        case .errors: row.kind == .failure || row.kind == .refused
        case .messages: row.kind == .message || row.kind == .refused
        case .files: row.kind == .file
        }
    }
}

/// The counts in the timeline header: sessions, messages, waits and errors in the range.
public struct HistoryCounts: Sendable, Equatable {
    public var sessions = 0
    public var messages = 0
    public var waits = 0
    public var errors = 0

    public init() {}

    public var text: String {
        [plural(sessions, "session"), plural(messages, "message"), plural(waits, "wait"), plural(errors, "error")]
            .joined(separator: " · ")
    }

    private func plural(_ count: Int, _ word: String) -> String {
        "\(count) \(word)" + (count == 1 ? "" : "s")
    }
}

/// What the strip over the lanes draws: the 5-hour window, or tokens or cost per hour stacked by session.
public enum UsageMode: String, Sendable, CaseIterable, Identifiable {
    case window, tokens, cost

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .window: "5-hour window"
        case .tokens: "Tokens per hour"
        case .cost: "Cost per hour"
        }
    }
}

/// The readings of the range for the usage strip.
public struct UsageTrack: Sendable, Equatable {
    /// One reading of the 5-hour window. A reset draws as a drop to zero.
    public struct Point: Sendable, Equatable {
        public var at: Date
        public var used: Double
    }

    /// One hour of tokens and cost, per lane.
    public struct Hour: Sendable, Equatable {
        public var start: Date
        public var tokens: [NodeID: TokenCount] = [:]
        public var cost: [NodeID: Decimal] = [:]
    }

    public var window: [Point] = []
    public var resets: [Date] = []
    public var hours: [Hour] = []

    public init() {}
}
