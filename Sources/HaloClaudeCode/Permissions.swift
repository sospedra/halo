import Foundation
import HaloKit

extension ClaudeCodeProvider {
    /// C6: answers the held PermissionRequest connection. Refused when nothing holds the request any more:
    /// the terminal answered first, the session moved on, the hold expired or the provider stopped.
    /// Unsupported while the link is not hooked, as for any command without its capability.
    /// An answer other than pass reaches the agent now, so the loop unblocks it now, not at its next hook.
    func performDecide(_ id: PermissionID, _ decision: Decision) async -> CommandResult {
        guard capabilities.contains(.permissions) else { return .unsupported }
        let reply = PermissionReply.held(decision, suggestion: SuggestionBook.shared.take(id))
        guard shared.holds.answer(id, reply) else { return .refused(PermissionReply.closed) }
        if decision != .pass { shared.inbox.read { $0 }?.yield(.decided(id, at: options.now())) }
        return .done
    }
}

extension Mapping {
    /// Decision 9.4 for an answer from Halo: the agent that waited on the request is unblocked, and its hold
    /// leaves the ledger, so its next hook unblocks nothing again.
    static func decided(_ id: PermissionID, at: Date, _ ledger: inout Ledger) -> [Event] {
        let holder = ledger.sessions.lazy.compactMap { session, record in
            record.holds.first { $0.value == id }.map { (session: session, agent: $0.key) }
        }.first
        guard let holder else { return [] }
        ledger.sessions[holder.session]?.holds[holder.agent] = nil
        let node = ledger.node(session: holder.session, agent: holder.agent)
        var draft = Draft(base: "decided:" + id.raw, home: node, at: at)
        draft.add(.unblocked, on: node)
        return draft.events
    }
}

/// C6: the reply Claude Code reads from a held PermissionRequest, as hookSpecificOutput.decision.
public enum PermissionReply {
    static let closed = "The request is already closed"
    /// The message Claude reads when the person denies with no message of their own.
    static let denied = "The person denied this in Halo."

    /// The JSON body of a decision. Nil for pass, which the hook server answers with 204 and no body.
    /// `suggestion` is the first addRules suggestion of the request, as compact JSON (decision 9.5).
    public static func body(_ decision: Decision, suggestion: String?) -> Data? {
        guard let verdict = verdict(decision, suggestion: suggestion) else { return nil }
        let output: JSONValue = .object([
            "hookSpecificOutput": .object(["hookEventName": .string("PermissionRequest"), "decision": verdict]),
        ])
        return Data(output.compact.utf8)
    }

    static func held(_ decision: Decision, suggestion: String?) -> HeldReply {
        body(decision, suggestion: suggestion).map(HeldReply.decision) ?? .pass
    }

    static func verdict(_ decision: Decision, suggestion: String?) -> JSONValue? {
        switch decision {
        case .allow: allowOnce
        case .allowAlways: allowAlways(suggestion)
        case .deny(let message, let stop): deny(message, stop: stop)
        case .pass: nil
        }
    }

    static let allowOnce: JSONValue = .object(["behavior": .string("allow")])

    /// Decision 9.5: the first addRules suggestion becomes updatedPermissions. With no such suggestion it allows once.
    static func allowAlways(_ suggestion: String?) -> JSONValue {
        guard let rule = suggestion.flatMap({ JSONValue.parse(Data($0.utf8)) }), rule["type"]?.string == "addRules" else {
            return allowOnce
        }
        return .object(["behavior": .string("allow"), "updatedPermissions": .array([rule])])
    }

    /// Deny tells Claude why. Stop also sets interrupt, which ends the turn.
    static func deny(_ message: String?, stop: Bool) -> JSONValue {
        let text = message.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        var fields: [String: JSONValue] = ["behavior": .string("deny"), "message": .string(text ?? denied)]
        if stop { fields["interrupt"] = .bool(true) }
        return .object(fields)
    }
}

/// The first addRules suggestion of each held request, kept until Halo answers it, so allowAlways can build on it.
/// The engine notes the events of every mapped hook here. Only the newest entries stay.
final class SuggestionBook: Sendable {
    static let shared = SuggestionBook()
    static let limit = 256

    private let entries = Locked<[(id: PermissionID, rule: String)]>([])

    /// Keeps the suggestion of each permission request among the events. A request with no rule clears an older one.
    func note(_ events: [Event]) {
        for case .blocked(.permission(let request)) in events.map(\.kind) {
            entries.write { book in
                book.removeAll { $0.id == request.id }
                guard let rule = request.suggestion else { return }
                book = Array((book + [(request.id, rule)]).suffix(Self.limit))
            }
        }
    }

    /// The suggestion of a request, removed from the book.
    func take(_ id: PermissionID) -> String? {
        entries.write { book in
            guard let index = book.firstIndex(where: { $0.id == id }) else { return nil }
            return book.remove(at: index).rule
        }
    }
}
