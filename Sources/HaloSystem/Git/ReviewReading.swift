import Foundation
import HaloKit

/// Turns the output of `gh pr view --json number,statusCheckRollup` into a Review.
enum ReviewReading {
    private struct Payload: Decodable {
        var number: Int
        var statusCheckRollup: [Check]?
    }

    /// A check run has status and conclusion. A commit status has state.
    private struct Check: Decodable {
        var status: String?
        var conclusion: String?
        var state: String?
    }

    private enum Outcome: Comparable { case passed, pending, failed }

    static func review(from data: Data) -> Review? {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        return Review(number: payload.number, checks: checks(payload.statusCheckRollup ?? []))
    }

    /// One failed check fails the whole. Else one pending check keeps it pending.
    private static func checks(_ rollup: [Check]) -> Review.Checks {
        switch rollup.map(outcome).max() {
        case nil: .none
        case .passed: .passed
        case .pending: .pending
        case .failed: .failed
        }
    }

    private static func outcome(_ check: Check) -> Outcome {
        if let state = check.state { return outcome(state: state) }
        guard check.status == "COMPLETED" else { return .pending }
        return outcome(conclusion: check.conclusion ?? "")
    }

    private static func outcome(state: String) -> Outcome {
        switch state {
        case "SUCCESS": .passed
        case "PENDING", "EXPECTED": .pending
        default: .failed
        }
    }

    private static func outcome(conclusion: String) -> Outcome {
        switch conclusion {
        case "SUCCESS", "NEUTRAL", "SKIPPED": .passed
        case "": .pending
        default: .failed
        }
    }
}
