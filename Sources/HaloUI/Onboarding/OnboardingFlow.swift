import Foundation
import HaloKit

/// The seven steps of the onboarding and where it opens (§ Screens › Onboarding).
/// `onboarding.step` holds the step until step 7 ends. Then it holds 0, and the onboarding opens only from Help.
public enum OnboardingFlow {
    public static let stepKey = "onboarding.step"
    public static let first = 1
    public static let connect = 2
    public static let permissions = 3
    public static let readSession = 4
    public static let readSky = 5
    public static let keys = 6
    public static let last = 7
    public static let steps = first...last
    /// The value of `onboarding.step` once step 7 ended.
    public static let ended = 0

    /// The step the onboarding opens at when the app starts. Nil once it ended.
    public static func entry(_ settings: [String: SettingValue]) -> Int? {
        guard let stored = stored(settings) else { return first }
        return steps.contains(stored) ? stored : nil
    }

    /// The step Help › Welcome to Halo opens at: the stored step, else the first.
    public static func resume(_ settings: [String: SettingValue]) -> Int {
        stored(settings).flatMap { steps.contains($0) ? $0 : nil } ?? first
    }

    static func stored(_ settings: [String: SettingValue]) -> Int? {
        guard case .number(let value) = settings[stepKey] else { return nil }
        return Int(exactly: value)
    }

    /// The titles of the footer buttons of a step. Step 1 has no way back.
    public static func buttons(_ step: Int) -> (primary: String, secondary: String?) {
        switch step {
        case first: ("Get started", nil)
        case connect: ("Connect", "Not now")
        case last: ("Open Halo", "Back")
        default: ("Continue", "Back")
        }
    }
}

/// A macOS prompt: notifications, which a click on Allow asks for, and Automation for a terminal,
/// which macOS asks by itself the first time Halo focuses one.
public enum OnboardingAsk: String, Sendable, Hashable, CaseIterable {
    case notifications, terminals
}

/// What macOS answered. Unavailable: there is nothing to ask yet, such as no terminal running.
public enum OnboardingGrant: Sendable, Equatable {
    case allowed, denied, unavailable
}

/// The window the onboarding lives in: chart 12 takes its steps, and the hub takes its intents.
public struct OnboardingWindow {
    public var handle: @MainActor (UIEvent) -> Void
    public var send: @MainActor (Intent) -> Void

    public init(handle: @escaping @MainActor (UIEvent) -> Void, send: @escaping @MainActor (Intent) -> Void) {
        self.handle = handle
        self.send = send
    }
}

/// What the onboarding asks of the app around it. HaloUI imports no system framework, so the app answers.
public struct OnboardingSystem {
    /// Shows the macOS prompt and returns the answer.
    public var ask: @MainActor (OnboardingAsk) async -> OnboardingGrant
    /// The answer macOS holds to an ask, read with no prompt. Nil when the person has not answered yet.
    public var read: @MainActor (OnboardingAsk) async -> OnboardingGrant? = { _ in nil }
    /// The setup steps the providers list now, by World.setup key "<provider>/<step id>".
    public var steps: @MainActor () async -> [String: SetupStep]
    /// Shows the sessions that stay read-only until they restart.
    public var showReadOnly: @MainActor ([NodeID]) -> Void
    /// Step 7 offers to link the halo command into ~/.local/bin. Nil leaves the offer out.
    public var commandLink: CommandLinkOffer?
    /// Opens the pane of System Settings where the person changes the answer to an ask.
    public var openSettings: @MainActor (OnboardingAsk) -> Void = { SystemSettings.open($0) }

    public init(
        ask: @escaping @MainActor (OnboardingAsk) async -> OnboardingGrant,
        steps: @escaping @MainActor () async -> [String: SetupStep],
        showReadOnly: @escaping @MainActor ([NodeID]) -> Void
    ) {
        self.ask = ask
        self.steps = steps
        self.showReadOnly = showReadOnly
    }

    /// A system that asks nothing, lists no step and opens nothing, for previews and tests.
    @MainActor public static var quiet: OnboardingSystem {
        var system = OnboardingSystem(ask: { _ in .unavailable }, steps: { [:] }, showReadOnly: { _ in })
        system.openSettings = { _ in }
        return system
    }
}
