import Foundation
import HaloKit

extension ClaudeCodeProvider {
    /// C7 with decision 9.7. The link then reports agentNotifies with the new value.
    /// Without hooks Halo cannot post for Claude Code, so it does not take the notices. It always gives them back,
    /// whatever the link, so Claude Code never stays silent after Halo quits.
    func performOwnNotifications(_ own: Bool) async -> CommandResult {
        guard !own || capabilities.contains(.notifications) else { return .unsupported }
        do {
            try NotificationKeys.set(own: own, settings: options.paths.settingsFile, config: haloConfigFile)
        } catch {
            return .refused(error.localizedDescription)
        }
        refreshLink()
        return .done
    }

    /// Halo's config.json. The app keeps the transcript offsets in its data folder, so the config sits beside them.
    var haloConfigFile: URL {
        options.paths.offsetsFile?.deletingLastPathComponent().appending(path: "config.json")
            ?? HaloConfig.file(home: options.paths.claudeFolder.deletingLastPathComponent())
    }
}

/// Claude Code's three notification keys in settings.json (decision 9.7), and their saved copy
/// under `notifications` in Halo's config. Halo changes no other key.
enum NotificationKeys {
    static let channel = "preferredNotifChannel"
    static let names = [channel, "inputNeededNotifEnabled", "agentPushNotifEnabled"]
    static let configKey = "notifications"
    static let off: [String: JSONValue] = [
        channel: .string("notifications_disabled"), "inputNeededNotifEnabled": .bool(false), "agentPushNotifEnabled": .bool(false),
    ]

    static func set(own: Bool, settings: URL, config: URL) throws {
        if own { return try take(settings, config) }
        try giveBack(settings, config)
    }

    /// Saves the person's values once, before the first change, then turns Claude Code's notices off.
    /// A second call keeps the first copy, so it never saves Halo's own values.
    static func take(_ settingsFile: URL, _ configFile: URL) throws {
        try SettingsFile.edit(settingsFile) { settings in
            let mine = settings.filter { names.contains($0.key) }
            try HaloConfig.edit(configFile) { config in
                if config[configKey] == nil { config[configKey] = .object(mine) }
            }
            settings.merge(off) { _, halo in halo }
        }
    }

    /// Puts the saved values back and removes a key that was absent. Then it drops the saved copy,
    /// so a refused give-back keeps it for the next try.
    static func giveBack(_ settingsFile: URL, _ configFile: URL) throws {
        guard let saved = try HaloConfig.fields(configFile)[configKey]?.object else { return }
        try SettingsFile.edit(settingsFile) { settings in
            for name in names { settings[name] = saved[name] }
        }
        try HaloConfig.edit(configFile) { $0[configKey] = nil }
    }
}
