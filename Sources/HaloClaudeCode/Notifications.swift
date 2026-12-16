import Foundation
import HaloKit

extension ClaudeCodeProvider {
    /// C7 with decision 9.7. The link then reports agentNotifies with the new value.
    /// Without hooks Halo cannot post for Claude Code, so it leaves the settings alone.
    func performOwnNotifications(_ own: Bool) async -> CommandResult {
        guard capabilities.contains(.notifications) else { return .unsupported }
        do {
            try NotificationKeys.set(own: own, settings: options.paths.settingsFile, config: haloConfigFile)
        } catch {
            return .refused("Halo could not change \(options.paths.settingsFile.lastPathComponent): \(error.localizedDescription)")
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
        let settings = SettingsFile.read(settingsFile).object ?? [:]
        var config = HaloConfig.read(configFile)
        if config[configKey] == nil {
            config[configKey] = .object(settings.filter { names.contains($0.key) })
            try HaloConfig.write(config, to: configFile)
        }
        try SettingsFile.write(.object(settings.merging(off) { _, halo in halo }), to: settingsFile)
    }

    /// Puts the saved values back and removes a key that was absent. Then it drops the saved copy.
    static func giveBack(_ settingsFile: URL, _ configFile: URL) throws {
        var config = HaloConfig.read(configFile)
        guard let saved = config[configKey]?.object else { return }
        var settings = SettingsFile.read(settingsFile).object ?? [:]
        for name in names { settings[name] = saved[name] }
        try SettingsFile.write(.object(settings), to: settingsFile)
        config[configKey] = nil
        try HaloConfig.write(config, to: configFile)
    }
}
