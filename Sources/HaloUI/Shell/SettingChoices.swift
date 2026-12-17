import HaloKit

/// The settings a person chose in the window that no patch confirmed yet.
///
/// A patch reaches the window after every patch before it, and the first scan makes thousands, so a choice
/// shows at once and waits here for its patch. A patch with the chosen value confirms the choice.
/// A patch with another value is older than the choice, so the choice stays over it.
struct SettingChoices: Sendable {
    private var open: [String: SettingValue] = [:]

    var isEmpty: Bool { open.isEmpty }

    func holds(_ key: String) -> Bool { open[key] != nil }

    mutating func choose(_ setting: Setting) {
        open[setting.key] = setting.value
    }

    /// Closes the choices these values confirm.
    mutating func confirm(_ settings: [String: SettingValue]) {
        open = open.filter { settings[$0.key] != $0.value }
    }

    /// Core refused the choice. False when the person chose another value since.
    mutating func drop(_ setting: Setting) -> Bool {
        guard open[setting.key] == setting.value else { return false }
        open[setting.key] = nil
        return true
    }

    /// The settings the window shows: Core's values under the open choices.
    func shown(over stored: [String: SettingValue]) -> [String: SettingValue] {
        stored.merging(open) { _, chosen in chosen }
    }
}
