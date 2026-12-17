import Foundation

extension Charts {
    /// Chart 8. One instance per provider. The instance is the provider ID.
    /// The reducer stores every `set` intent in `World.settings` before the step, so "the choice" is stored.
    public static let notificationOwnership = Chart<Scope, Event>(id: "notificationOwnership", initial: "unknown", states: [
        "unknown": Row(on: [
            "agentNotifies": [
                Go(to: "haloOwns", when: Own.agent(false)),
                Go(to: "agentOwns", when: Own.agent(true, choices: ["ask", "agent"])),
                Go(when: Own.agent(true, choices: ["halo"]), run: [Own.take]),
            ],
        ]),
        "agentOwns": Row(on: [
            "agentNotifies": [
                Go(when: Own.agent(true, choices: ["halo"]), run: [Own.take]),
                Go(to: "haloOwns", when: Own.agent(false)),
            ],
            "intent": [Go(when: Own.chosen("halo"), run: [Own.take])],
        ]),
        "haloOwns": Row(on: [
            "agentNotifies": [
                Go(to: "agentOwns", when: Own.agent(true, choices: ["ask", "agent"])),
                Go(when: Own.agent(true, choices: ["halo"]), run: [Own.take]),
            ],
            "intent": [Go(when: Own.chosen("agent"), run: [Own.giveBack])],
            "lifecycle": [Go(when: Own.draining, run: [Own.giveBack])],
        ]),
    ])
}

/// The guards and actions of chart 8. The person's choice is the setting `notifications.owner`: ask, halo or agent.
enum Own {
    static let key = "notifications.owner"

    static func choice(_ scope: Scope) -> String { scope.text(key) ?? "ask" }

    static func agent(_ notifies: Bool, choices: Set<String>? = nil) -> Test {
        { scope, event in
            guard case .agentNotifies(notifies) = event.kind else { return false }
            return choices?.contains(choice(scope)) ?? true
        }
    }

    static func chosen(_ owner: String) -> Test {
        { _, event in
            guard case .set(let setting) = event.intent else { return false }
            return setting.key == key && setting.value == .text(owner)
        }
    }

    static let draining: Test = { scope, _ in Core.isDraining(scope.world) && choice(scope) == "halo" }

    static let take: Act = { scope, _ in [.command(ProviderID(scope.instance), .ownNotifications(true))] }

    static let giveBack: Act = { scope, _ in [.command(ProviderID(scope.instance), .ownNotifications(false))] }
}
