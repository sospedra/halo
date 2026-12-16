import Foundation

extension Charts {
    /// Chart 13. One instance per setup step of a provider. The instance is "<provider>/<step id>".
    /// `lifecycle(.setupListed)` starts it in missing: a provider still lists the step.
    /// The switch of a step is the setting "setup.<provider>/<step id>". The reducer stores it before the step.
    public static let setupStep = Chart<Scope, Event>(id: "setupStep", initial: "missing", states: [
        "missing": Row(on: [
            "intent": [Go(to: "applying", when: Setup.switched(true)), Go(to: "declined", when: Setup.switched(false))],
        ]),
        "declined": Row(on: ["intent": [Go(to: "applying", when: Setup.switched(true))]]),
        "failed": Row(on: ["intent": [Go(to: "applying", when: Setup.switched(true))]]),
        "applying": Row(on: [
            "lifecycle": [
                Go(to: "applied", when: Setup.applied(wanted: true)),
                Go(to: "missing", when: Setup.applied(wanted: false)),
                Go(to: "failed", when: Setup.failed, run: [Setup.keepReason]),
            ],
        ]),
        "applied": Row(on: [
            "intent": [Go(to: "applying", when: Setup.switched(false))],
            "lifecycle": [Go(to: "missing", when: Setup.listed)],
        ]),
    ])
}

/// The guards of chart 13.
public enum Setup {
    /// The setting that holds the switch of a step.
    public static func key(_ provider: ProviderID, _ step: String) -> String { "setup.\(provider.raw)/\(step)" }

    static func switched(_ on: Bool) -> Test {
        { scope, event in
            guard case .set(let setting) = event.intent else { return false }
            return setting.key == "setup.\(scope.instance)" && setting.value == .bool(on)
        }
    }

    static func names(_ scope: Scope, _ event: Event, _ step: String) -> Bool {
        "\(event.provider.raw)/\(step)" == scope.instance
    }

    /// The step applied. With the switch off it was the reverted step, so the change is missing again.
    static func applied(wanted: Bool) -> Test {
        { scope, event in
            guard case .setupApplied(let step)? = event.lifecycle, names(scope, event, step) else { return false }
            return (scope.world.settings["setup.\(scope.instance)"] == .bool(true)) == wanted
        }
    }

    static let failed: Test = { scope, event in
        guard case .setupFailed(let step, _)? = event.lifecycle else { return false }
        return names(scope, event, step)
    }

    /// The provider lists an applied step again: someone removed the change by hand.
    static let listed: Test = { scope, event in
        guard case .setupListed(let step)? = event.lifecycle else { return false }
        return names(scope, event, step)
    }

    static let keepReason: Act = { scope, event in
        if case .setupFailed(_, let reason)? = event.lifecycle { scope.world.setupReasons[scope.instance] = reason }
        return []
    }
}
