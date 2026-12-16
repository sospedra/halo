import Foundation
import HaloKit

/// The settings the app shell acts on besides the Dock and menu bar icons: the view the window opens on,
/// the sound of notices, updates, the hook address, and the buttons that ask for one act.
extension ShellSettings {
    public static let openOn = "general.openOn"
    public static let sound = "notifications.sound"
    public static let install = "updates.install"
    public static let channel = "updates.channel"
    public static let port = "advanced.port"
    public static let newToken = "advanced.newToken"

    /// General › Open on: the key that takes the window to History at launch. Nil keeps the graph.
    public static func opening(_ settings: [String: SettingValue]) -> UIEvent? {
        settings[openOn] == .text("history") ? .key(UIKeys.history) : nil
    }

    /// A button such as Check now asks again with each new value. Off never asks.
    public static func asks(_ value: SettingValue) -> Bool { value != .bool(false) }

    /// Updates › Install updates and Channel, as Sparkle takes them.
    public struct UpdatePolicy: Sendable, Equatable {
        /// Download in the background and install at the next restart. Off asks first.
        public var automatic: Bool
        /// The appcast channels beside the default one: "beta", or none for stable.
        public var channels: Set<String>

        public init(automatic: Bool, channels: Set<String>) {
            self.automatic = automatic
            self.channels = channels
        }
    }

    public static func updates(_ settings: [String: SettingValue]) -> UpdatePolicy {
        UpdatePolicy(automatic: settings[install] != .text("ask"), channels: settings[channel] == .text("beta") ? ["beta"] : [])
    }

    /// Advanced › Port: the hook port to save, when it is one a person may bind. It applies at the next launch.
    public static func hookPort(_ settings: [String: SettingValue]) -> UInt16? {
        guard case .number(let value)? = settings[port], let chosen = UInt16(exactly: value), chosen >= 1024 else { return nil }
        return chosen
    }
}

/// The setting values a surface already acted on. The whole-World patch of each launch repeats every setting,
/// so only a value that differs from the one seen before is a new request.
public struct SeenSettings: Sendable {
    private var values: [String: SettingValue]

    public init(_ settings: [String: SettingValue] = [:]) {
        values = settings
    }

    /// The key's value in the patch, when it is new.
    public mutating func fresh(_ key: String, in patch: WorldPatch) -> SettingValue? {
        guard let value = patch.settings[key], values[key] != value else { return nil }
        values[key] = value
        return value
    }
}
