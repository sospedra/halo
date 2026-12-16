import Foundation
import HaloKit

/// One tool call of the Activity tab: its verb, summary, duration and result.
public struct ActivityCall: Sendable, Equatable, Identifiable {
    public let id: ToolCallID
    public let subject: NodeID
    public let call: ToolCall
    public let started: Date
    public var ended: Date?
    public var outcome: ToolOutcome?

    public var duration: TimeInterval? { ended.map { $0.timeIntervalSince(started) } }
    public var failed: Bool {
        if case .failed = outcome { return true }
        return false
    }
}

/// The calls of one turn, newest first.
public struct ActivityTurn: Sendable, Equatable, Identifiable {
    public let started: Date
    public let summary: String
    public var calls: [ActivityCall]

    public var id: Date { started }
}

/// Builds the Activity, Files, Tools, Calls and Changes tabs from the events of the History log.
public enum ActivityLog {
    /// Tool calls grouped by turn, newest turn first, each turn newest call first.
    public static func turns(_ events: [Event]) -> [ActivityTurn] {
        var turns: [ActivityTurn] = []
        var open: [ToolCallID: (Int, Int)] = [:]
        for event in events.sorted(by: { $0.at < $1.at }) {
            switch event.kind {
            case .turnStarted(let turn):
                turns.append(ActivityTurn(started: event.at, summary: turn.summary, calls: []))
            case .toolStarted(let call):
                if turns.isEmpty { turns.append(ActivityTurn(started: event.at, summary: "", calls: [])) }
                open[call.id] = (turns.count - 1, turns[turns.count - 1].calls.count)
                turns[turns.count - 1].calls.append(ActivityCall(id: call.id, subject: event.subject, call: call, started: event.at))
            case .toolEnded(let id, let outcome):
                guard let (turn, index) = open.removeValue(forKey: id) else { continue }
                turns[turn].calls[index].ended = event.at
                turns[turn].calls[index].outcome = outcome
            default:
                continue
            }
        }
        return turns.filter { !$0.calls.isEmpty }.reversed().map { turn in
            ActivityTurn(started: turn.started, summary: turn.summary, calls: turn.calls.reversed())
        }
    }

    /// Every call, newest first.
    public static func calls(_ events: [Event]) -> [ActivityCall] {
        turns(events).flatMap(\.calls)
    }

    /// Every file a call read or wrote, newest first, once each.
    public static func files(_ events: [Event]) -> [(path: String, verb: ToolVerb)] {
        var seen: Set<String> = []
        return calls(events).flatMap { call in call.call.paths.map { ($0, call.call.verb) } }.filter { seen.insert($0.0).inserted }
    }

    /// The calls through one connection, newest first.
    public static func calls(_ events: [Event], server: String) -> [ActivityCall] {
        calls(events).filter { $0.call.server == server }
    }

    /// The tools of a connection with their call counts, most called first.
    public static func tools(_ events: [Event], server: String) -> [(tool: String, count: Int)] {
        let counts = Dictionary(grouping: calls(events, server: server), by: \.call.tool).mapValues(\.count)
        return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, $0.value) }
    }

    /// The calls that read or wrote one file, newest first.
    public static func calls(_ events: [Event], path: String) -> [ActivityCall] {
        calls(events).filter { $0.call.paths.contains(path) }
    }

    /// The SF Symbol of a verb.
    public static func symbol(_ verb: ToolVerb) -> String {
        switch verb {
        case .read: "doc.text.magnifyingglass"
        case .write: "pencil"
        case .run: "terminal"
        case .search: "magnifyingglass"
        case .fetch: "globe"
        case .spawn: "person.2"
        case .message: "bubble.left.and.bubble.right"
        case .call: "hexagon"
        case .other: "wrench.and.screwdriver"
        }
    }
}
