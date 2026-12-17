import AppKit

/// The panes of System Settings that hold the answer to an ask of the onboarding.
public enum SystemSettings {
    static let notifications = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    static let automation = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"

    /// The pane of an ask. Notifications opens on the app with this bundle id, when there is one.
    public static func pane(of ask: OnboardingAsk, bundle: String?) -> URL? {
        switch ask {
        case .notifications: URL(string: notifications + (bundle.map { "?id=\($0)" } ?? ""))
        case .terminals: URL(string: automation)
        }
    }

    @MainActor static func open(_ ask: OnboardingAsk) {
        guard let pane = pane(of: ask, bundle: Bundle.main.bundleIdentifier) else { return }
        NSWorkspace.shared.open(pane)
    }
}
