import Foundation
import HaloKit
import XCTest

/// Paths of the repository fixtures. This file is Tests/ProviderTests/Support.swift.
enum Fixture {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let measured = root.appending(path: "Fixtures/0b")
    static let ours = root.appending(path: "Fixtures/1c")
    static let busyDayHooks = measured.appending(path: "busy-day-hooks.jsonl")

    static func hook(_ name: String) throws -> Data {
        try Data(contentsOf: measured.appending(path: "hooks/\(name).json"))
    }

    static func transcript(_ name: String) throws -> Data {
        try Data(contentsOf: measured.appending(path: "transcripts/\(name)"))
    }

    /// One recorded hook of the busy day: when it arrived, through which door, and its payload.
    struct Recorded {
        let at: Date
        let viaCommand: Bool
        let payload: Data
    }

    static func busyDay() throws -> [Recorded] {
        let text = try String(contentsOf: busyDayHooks, encoding: .utf8)
        return try text.split(whereSeparator: \.isNewline).map { line in
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let at = try XCTUnwrap(date(object["at"] as? String))
            let payload = try JSONSerialization.data(withJSONObject: try XCTUnwrap(object["payload"]))
            return Recorded(at: at, viaCommand: object["via"] as? String == "command", payload: payload)
        }
    }

    static func date(_ text: String?) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.flatMap { formatter.date(from: $0) }
    }

    /// A payload with some fields replaced, for a variant the recording does not hold.
    static func edited(_ payload: Data, _ changes: [String: Any]) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        for (key, value) in changes { object[key] = value }
        return try JSONSerialization.data(withJSONObject: object)
    }
}

/// The Session chart table of the spec (§ 1. Session), with decision 9.4, as a checker of one node's events.
/// It names the first step the chart table has no row for.
struct SessionSequence {
    enum Phase: String { case new, idle, thinking, tool, blocked, sleeping, dormant, ended }

    private(set) var phase = Phase.new
    private var open: Set<ToolCallID> = []

    static let live: Set<Phase> = [.idle, .thinking, .tool, .blocked, .sleeping]
    static let running: Set<Phase> = [.idle, .thinking, .tool, .sleeping]

    /// Applies one event. Returns why the step is illegal, or nil.
    mutating func apply(_ kind: EventKind) -> String? {
        switch kind {
        case .appeared: return move(from: [.new, .dormant], to: .idle, kind)
        case .turnStarted: return startTurn(kind)
        case .toolStarted(let call): return startTool(call.id, kind)
        case .toolEnded(let id, _): return endTool(id, kind)
        case .blocked: return move(from: [.thinking, .tool, .idle, .sleeping], to: .blocked, kind)
        case .unblocked: return move(from: [.blocked], to: .thinking, kind)
        case .turnEnded: return endTurn(kind)
        case .slept: return move(from: [.idle, .sleeping], to: .sleeping, kind)
        case .vanished: return move(from: Self.running, to: .dormant, kind)
        case .ended: return move(from: Self.running.union([.dormant]), to: .ended, kind)
        case .linked: return phase == .new ? "linked before appeared" : nil
        default: return fact(kind)
        }
    }

    private mutating func move(from allowed: Set<Phase>, to next: Phase, _ kind: EventKind) -> String? {
        guard allowed.contains(phase) else { return "\(kind.name) in \(phase.rawValue)" }
        phase = next
        return nil
    }

    private mutating func startTurn(_ kind: EventKind) -> String? {
        guard phase != .thinking, phase != .tool else { return nil }
        return move(from: [.idle, .sleeping, .dormant], to: .thinking, kind)
    }

    private mutating func startTool(_ id: ToolCallID, _ kind: EventKind) -> String? {
        open.insert(id)
        return move(from: [.thinking, .tool], to: .tool, kind)
    }

    private mutating func endTool(_ id: ToolCallID, _ kind: EventKind) -> String? {
        guard open.remove(id) != nil else { return "toolEnded for a call that is not open" }
        return move(from: [.thinking, .tool], to: open.isEmpty ? .thinking : .tool, kind)
    }

    private mutating func endTurn(_ kind: EventKind) -> String? {
        open = []
        return move(from: Self.running, to: .idle, kind)
    }

    /// Readings, messages and unknown hooks change no state. They need a node that is not ended.
    private func fact(_ kind: EventKind) -> String? {
        guard phase != .new, phase != .ended else { return "\(kind.name) in \(phase.rawValue)" }
        return nil
    }
}

enum Legality {
    static let agentPrefixes = ["claude-code/session/", "claude-code/subagent/", "claude-code/teammate/"]

    /// Every illegal step, as "node: reason", for the agent nodes of a sequence of events.
    static func problems(in events: [Event]) -> [String] {
        var sequences: [NodeID: SessionSequence] = [:]
        var problems: [String] = []
        for event in events where agentPrefixes.contains(where: event.subject.raw.hasPrefix) {
            if let problem = sequences[event.subject, default: SessionSequence()].apply(event.kind) {
                problems.append("\(event.subject.raw): \(problem)")
            }
        }
        return problems
    }

    /// The events a store could not keep: a repeated id, or one that does not survive the JSON round trip.
    /// HaloJSON writes milliseconds by truncation, so a time may come back up to 1 ms earlier.
    static func storageProblems(in events: [Event]) -> [String] {
        let repeated = Dictionary(grouping: events, by: \.id).filter { $0.value.count > 1 }.map { "repeated id \($0.key.raw)" }
        let encoder = HaloJSON.encoder()
        let decoder = HaloJSON.decoder()
        let broken = events.filter { event in
            guard let copy = (try? encoder.encode(event)).flatMap({ try? decoder.decode(Event.self, from: $0) }) else { return true }
            let same = copy.id == event.id && copy.subject == event.subject && copy.provider == event.provider
            return !same || copy.kind.name != event.kind.name || abs(copy.at.timeIntervalSince(event.at)) > 0.002
        }.map { "no round trip for \($0.id.raw)" }
        return repeated.sorted() + broken
    }
}
