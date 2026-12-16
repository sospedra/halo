import Foundation
import HaloKit

/// The words VoiceOver reads for readings: times, counts, tasks and money.
enum SpeechWords {
    /// The exact time. It holds still under VoiceOver, where "2m" would change every minute.
    static func exact(_ date: Date) -> String { AskText.exact(date) }

    /// The verb of a call in flight with its whole first line, such as "Running npm test".
    static func tool(_ call: ToolCall?) -> String {
        guard let call else { return "Working" }
        let summary = call.summary.split(separator: "\n").first.map(String.init) ?? ""
        return summary.isEmpty ? Captions.verb(call.verb) : Captions.verb(call.verb) + " " + summary
    }

    /// The word of a look, for the states the caption names the same way.
    static func look(_ look: NodeLook) -> String {
        switch look {
        case .thinking: "Thinking"
        case .needsYou: "Needs you"
        case .dormant: "Dormant"
        case .running: "Running"
        case .exitedOK: "Exited"
        case .ready: "Ready"
        case .calling: "Calling"
        case .failing: "Failing"
        case .fresh, .settled: "Written"
        case .missing: "Missing"
        default: "Idle"
        }
    }

    /// "1 subagent", "2 subagents".
    static func count(_ number: Int, _ singular: String, plural: String? = nil) -> String {
        "\(number) " + (number == 1 ? singular : plural ?? singular + "s")
    }

    /// "3 of 7 tasks", or "All 4 tasks done". No tasks reads nothing.
    static func tasks(_ tasks: TaskProgress) -> String? {
        guard tasks.total > 0 else { return nil }
        return tasks.done >= tasks.total ? "All \(count(tasks.total, "task")) done" : "\(tasks.done) of \(count(tasks.total, "task"))"
    }

    /// "1 dollar 84", "2 dollars", "84 cents".
    static func money(_ cost: Decimal) -> String {
        let total = Int((NSDecimalNumber(decimal: cost).doubleValue * 100).rounded())
        let (dollars, cents) = (total / 100, total % 100)
        guard dollars > 0 else { return count(cents, "cent") }
        let whole = count(dollars, "dollar")
        return cents == 0 ? whole : whole + " \(cents)"
    }
}
