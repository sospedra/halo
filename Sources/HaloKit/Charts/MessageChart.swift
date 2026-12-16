import Foundation

extension Charts {
    /// Chart 6. One instance per message on a `talks` edge. The instance is "<edge ID>#<hash>".
    /// The edge shows the state of its newest message, so a new message also ends the last one's refusal.
    public static let message = Chart<Scope, Event>(id: "message", initial: "travelling", states: [
        "travelling": Row(on: [
            "messageReceived": [Go(to: "delivered", when: Msg.sameHash, run: [Msg.count])],
            "messageRefused": [Go(to: "refused", when: Msg.sameHash)],
        ], after: [(.seconds(10), Go(to: "undelivered"))]),
        "delivered": Row(after: [(.seconds(10), Go(to: "steady"))]),
        "refused": Row(after: [(.seconds(600), Go(to: "steady"))], entry: [Msg.failed]),
        "undelivered": Row(after: [(.seconds(600), Go(to: "steady"))], entry: [Msg.failed]),
        "steady": Row(),
    ])
}

/// The guards and actions of chart 6.
public enum Msg {
    /// The instance of the message `hash` on `edge`.
    public static func instance(_ edge: EdgeID, _ hash: String) -> String { "\(edge.raw)#\(hash)" }

    static func edge(_ scope: Scope) -> EdgeID? {
        scope.instance.lastIndex(of: "#").map { EdgeID(String(scope.instance[..<$0])) }
    }

    static func end(_ event: Event) -> MessageEnd? {
        switch event.kind {
        case .messageSent(let end), .messageReceived(let end), .messageRefused(let end): end
        default: nil
        }
    }

    static let sameHash: Test = { scope, event in
        guard let id = edge(scope), let hash = end(event)?.hash else { return false }
        return scope.world.edges[id]?.hash == hash
    }

    static let count: Act = { scope, event in
        if let id = edge(scope) { scope.world.bump(id, at: event.at) }
        return []
    }

    static let failed: Act = { scope, _ in
        guard let id = edge(scope), let line = scope.world.edges[id] else { return [] }
        let body = "Not delivered: \(line.note ?? "")"
        return [scope.notice(Notice(id: NoticeID("\(scope.instance)/failed"), kind: .deliveryFailed, title: "", body: body, node: line.from))]
    }
}
