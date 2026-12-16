import Foundation

extension Charts {
    /// Chart 11. One instance per message from the composer. The instance is the ID of the intent event.
    public static let chatSend = Chart<Scope, Event>(id: "chatSend", initial: "sending", states: [
        "sending": Row(on: [
            "commandEnded": [
                Go(to: "delivered", when: Chat.answered { $0 == .done }),
                Go(to: "held", when: Chat.answered { $0 == .held }),
                Go(to: "refused", when: Chat.answered { $0 != .done && $0 != .held }, run: [Chat.refuse]),
            ],
        ], after: [(.seconds(10), Go(to: "refused", run: [Chat.noAnswer]))], entry: [Chat.deliver]),
        "held": Row(on: [
            "turnStarted": [Go(to: "delivered", when: Chat.carriesText)],
        ]),
        "refused": Row(on: [
            "intent": [Go(to: "sending", when: Chat.sameText)],
        ]),
        "delivered": Row(),
    ])
}

/// The guards and actions of chart 11, and the text a composer message becomes.
public enum Chat {
    static func send(_ scope: Scope) -> ChatSend? { scope.world.sends[EventID(scope.instance)] }

    /// The text with one footer line per session it mentions: name, session ID and folder.
    public static func expand(_ text: String, mentions: [NodeID], in world: World) -> String {
        let lines = mentions.compactMap { id in
            world.nodes[id].map { "@\($0.name): session \(id.raw), folder \($0.facts.folder ?? $0.project.raw)" }
        }
        return lines.isEmpty ? text : ([text, ""] + lines).joined(separator: "\n")
    }

    /// The hash that pairs a composer message with the turn it starts.
    public static func hash(_ text: String) -> String { SHA1.hex(of: text) }

    static func sent(_ event: Event, in world: World) -> (node: NodeID, text: String)? {
        guard case .send(let node, let text, let mentions) = event.intent else { return nil }
        return (node, expand(text, mentions: mentions, in: world))
    }

    static func answered(_ test: @escaping @Sendable (CommandResult) -> Bool) -> Test {
        { _, event in
            guard case (.deliver, let result)? = event.answer else { return false }
            return test(result)
        }
    }

    // MARK: Guards

    static let carriesText: Test = { scope, event in
        guard case .turnStarted(let turn) = event.kind else { return false }
        return turn.hash != nil && turn.hash == send(scope)?.hash
    }

    static let sameText: Test = { scope, event in
        guard let message = sent(event, in: scope.world), let pending = send(scope) else { return false }
        return message.node == pending.node && hash(message.text) == pending.hash
    }

    // MARK: Actions

    static let deliver: Act = { scope, event in
        guard let message = sent(event, in: scope.world), let node = scope.world.nodes[message.node] else { return [] }
        return [.command(node.provider, .deliver(message.node, text: message.text))]
    }

    static let refuse: Act = { scope, event in
        let reason: String
        switch event.answer?.1 {
        case .refused(let why): reason = why
        default: reason = "unsupported"
        }
        scope.world.sends[EventID(scope.instance)]?.reason = reason
        return []
    }

    static let noAnswer: Act = { scope, _ in
        scope.world.sends[EventID(scope.instance)]?.reason = "no answer"
        return []
    }
}
