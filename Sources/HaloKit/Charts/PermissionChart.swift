import Foundation

extension Charts {
    /// Chart 2. One instance per held permission request. The instance is the permission ID.
    /// A surface never reads `risk`: it sends what the person pressed, and these rows decide.
    public static let permission = Chart<Scope, Event>(id: "permission", initial: "pending", states: [
        "pending": Row(on: [
            "intent": [
                Go(to: "answered", when: Ask.decided { $0 == .allow(confirmed: false) && !$1 }, run: [Ask.decide]),
                Go(when: Ask.decided { $0 == .allow(confirmed: false) && $1 }, run: [Ask.hint]),
                Go(to: "answered", when: Ask.decided { d, _ in d == .allow(confirmed: true) }, run: [Ask.decide]),
                Go(to: "answered", when: Ask.alwaysAllowed(true), run: [Ask.decide]),
                Go(to: "answered", when: Ask.alwaysAllowed(false), run: [Ask.allowOnce]),
                Go(to: "answered", when: Ask.decided { d, _ in d.denies }, run: [Ask.decide]),
                Go(to: "passed", when: Ask.decided { d, _ in d == .pass }, run: [Ask.decide]),
            ],
            "blocked": [Go(to: "passed", when: Ask.handsOff, run: [Ask.pass])],
            "unblocked": [Go(to: "answeredElsewhere")],
            "toolEnded": [Go(to: "answeredElsewhere", when: Ask.sameCall)],
            "lifecycle": [Go(to: "dropped", when: Ask.coreDraining), Go(to: "dropped", when: Ask.restarted)],
            "providerChanged": [Go(to: "dropped", when: Ask.leavesHooked)],
        ], after: [(.seconds(600), Go(to: "expired"))], entry: [Ask.post], exit: [Ask.retract]),
        "answered": Row(on: [
            "commandEnded": [Go(to: "answeredElsewhere", when: Ask.refused)],
        ]),
        "passed": Row(isFinal: true),
        "answeredElsewhere": Row(isFinal: true),
        "expired": Row(isFinal: true),
        "dropped": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 2.
enum Ask {
    static let needsClick = "This command needs a click or ⌥⌘↩"
    /// Off: the agent shows its own dialog, and Halo passes every request it holds.
    static let answerKey = "permissions.answerInHalo"
    /// Off: Always allow allows once, as for a risky request.
    static let alwaysKey = "permissions.offerAlways"

    static func permission(_ scope: Scope) -> Permission? { scope.world.permissions[PermissionID(scope.instance)] }

    static func isHigh(_ scope: Scope) -> Bool {
        if case .high = permission(scope)?.risk { true } else { false }
    }

    static func decision(_ scope: Scope, _ event: Event) -> Decision? {
        guard case .decide(let id, let decision) = event.intent, id.raw == scope.instance else { return nil }
        return decision
    }

    /// A guard on the person's decision and on the risk: `test(decision, isHigh)`.
    static func decided(_ test: @escaping @Sendable (Decision, Bool) -> Bool) -> Test {
        { scope, event in decision(scope, event).map { test($0, isHigh(scope)) } ?? false }
    }

    /// Always allow keeps its standing rule only for a request that is not risky, while the setting offers it.
    static func keepsRule(_ scope: Scope) -> Bool {
        !isHigh(scope) && scope.isOn(alwaysKey, default: true)
    }

    static func alwaysAllowed(_ standing: Bool) -> Test {
        { scope, event in decision(scope, event) == .allowAlways && keepsRule(scope) == standing }
    }

    static func answersInHalo(_ scope: Scope) -> Bool { scope.isOn(answerKey, default: true) }

    static func command(_ scope: Scope, _ decision: Decision) -> [Effect] {
        guard let asked = permission(scope), let node = scope.world.nodes[asked.node] else { return [] }
        return [.command(node.provider, .decide(asked.id, decision))]
    }

    // MARK: Guards

    static let sameCall: Test = { scope, event in
        guard case .toolEnded(let call, _) = event.kind else { return false }
        return permission(scope)?.call.id == call
    }

    static let coreDraining: Test = { scope, _ in Core.isDraining(scope.world) }

    /// The runtime loaded the World at a start. A request still pending outlived the process that held it.
    static let restarted: Test = { _, event in event.lifecycle == .loaded }

    /// Halo shows nothing of a hidden session, so the agent's own dialog answers its requests too.
    static let handsOff: Test = { scope, _ in
        !answersInHalo(scope) || (permission(scope).map { scope.world.isHidden($0.node) } ?? false)
    }

    static let leavesHooked: Test = { _, event in
        guard case .providerChanged(let link) = event.kind else { return false }
        return link != Link.hooked
    }

    static let refused: Test = { scope, event in
        guard case (.decide(let id, _), .refused)? = event.answer else { return false }
        return id.raw == scope.instance
    }

    // MARK: Actions

    static let decide: Act = { scope, event in
        decision(scope, event).map { command(scope, $0) } ?? []
    }

    /// A risky command never gets a standing rule: allow it once.
    static let allowOnce: Act = { scope, _ in command(scope, .allow(confirmed: true)) }

    /// The agent shows its own dialog for the request.
    static let pass: Act = { scope, _ in command(scope, .pass) }

    static let hint: Act = { scope, event in
        var patch = WorldPatch(at: event.at)
        patch.hints[PermissionID(scope.instance)] = needsClick
        return [.publish(patch)]
    }

    /// The notice with actions. A risky request offers Show and Deny only. A request Halo passes posts nothing.
    static let post: Act = { scope, _ in
        guard answersInHalo(scope), let asked = permission(scope) else { return [] }
        let body = text(of: asked.call, scope)
        let title = scope.world.nodes[asked.node]?.name ?? ""
        let choices: [NoticeChoice] = isHigh(scope) ? [.open, .deny] : [.allow, .deny]
        let notice = Notice(id: NoticeID(scope.instance), kind: .needsYou, title: title, body: body,
                            node: asked.node, permission: asked.id, choices: choices)
        return [.notify(notice)]
    }

    static let retract: Act = { scope, _ in [.retract(NoticeID(scope.instance))] }

    /// The line of a notice about a request: the command, or only the tool while the setting hides commands.
    static func text(of call: ToolCall, _ scope: Scope) -> String {
        scope.isOn("notifications.hideCommands", default: false) ? call.tool : call.summary
    }
}

extension Decision {
    var denies: Bool {
        if case .deny = self { true } else { false }
    }
}
