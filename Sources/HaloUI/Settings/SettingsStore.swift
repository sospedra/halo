import HaloKit
import SwiftUI

/// A muted node or project, with the name Settings shows for it.
public struct MutedRow: Identifiable, Sendable, Hashable {
    public let target: MuteTarget
    public let title: String
    public var id: MuteTarget { target }
}

/// A hidden session or project, with the name Settings shows for it.
public struct HiddenRow: Identifiable, Sendable, Hashable {
    public let target: MuteTarget
    public let title: String
    public var id: MuteTarget { target }
}

/// The setting the launch reads to resume parked sessions: ask, always or never.
public enum ResumeSettings {
    public static let atLaunch = "sessions.resumeAtLaunch"
}

/// The window's copy of the settings table. Settings and the KeyMap read it. Every change goes to the core
/// as `Intent.set`, and shows at once: the patch that follows confirms it.
@MainActor @Observable public final class SettingsStore {
    public private(set) var values: [String: SettingValue] = [:]
    public private(set) var keyMap = KeyMap.standard
    public private(set) var muted: [MutedRow] = []
    public private(set) var hidden: [HiddenRow] = []
    /// Chart 8: Claude Code posts its own notices. The Notifications pane shows the callout.
    public private(set) var agentOwnsNotices = false
    public var pane = SettingsPane.general
    public var query = ""
    /// Values a file outside the World owns, such as Advanced › Port in config.json. Each shows in place of the
    /// World's copy and of the row's default, until the person changes the row here.
    public var configured: [String: SettingValue] = [:]
    @ObservationIgnored public var send: @MainActor (Intent) -> Void
    /// The buttons the app runs itself, such as Open the data folder.
    @ObservationIgnored public var perform: @MainActor (SettingButton) -> Void = { _ in }
    /// Advanced › Command line: the link of the halo command into ~/.local/bin. Nil hides the row.
    @ObservationIgnored public var commandLink: CommandLinkOffer?
    /// The moment a button is pressed. Tests pass a fixed one.
    @ObservationIgnored public var clock: @MainActor () -> Date = { Date() }

    public init(send: @escaping @MainActor (Intent) -> Void = { _ in }) {
        self.send = send
    }

    /// Takes the settings, the mutes and chart 8 of a whole World.
    public func show(_ world: World) {
        values = world.settings
        keyMap = KeyMap(settings: values)
        muted = Self.muted(world)
        hidden = Self.hidden(world)
        agentOwnsNotices = WorldFacts.agentOwnsNotices(world)
    }

    /// Follows one patch. `world` is the World after it.
    public func apply(_ patch: WorldPatch, to world: World) {
        if !patch.settings.isEmpty {
            values.merge(patch.settings) { _, new in new }
            if patch.settings.keys.contains(where: { $0.hasPrefix(KeyMap.settingPrefix) }) { keyMap = KeyMap(settings: values) }
        }
        if patch.muted != nil { muted = Self.muted(world) }
        if patch.hidden != nil { hidden = Self.hidden(world) }
        let owns = WorldFacts.agentOwnsNotices(world)
        if owns != agentOwnsNotices { agentOwnsNotices = owns }
    }

    /// The row's value, or its default.
    public func value(of row: SettingRow) -> SettingValue? {
        row.key.flatMap { configured[$0] ?? values[$0] } ?? row.fallback
    }

    /// Writes one setting.
    public func set(_ key: String, _ value: SettingValue) {
        values[key] = value
        configured[key] = nil
        if key.hasPrefix(KeyMap.settingPrefix) { keyMap = KeyMap(settings: values) }
        send(.set(Setting(key: key, value: value)))
    }

    /// A recorder took a key for a command.
    public func bind(_ chord: KeyChord, to command: KeyCommand) {
        let setting = KeyMap.setting(command, chord)
        set(setting.key, setting.value)
    }

    /// Reset all: every changed key back to the Keyboard table.
    public func resetShortcuts() {
        for setting in keyMap.resetAll() { set(setting.key, setting.value) }
    }

    public func unmute(_ target: MuteTarget) {
        muted.removeAll { $0.target == target }
        send(.mute(target, false))
    }

    public func unhide(_ target: MuteTarget) {
        hidden.removeAll { $0.target == target }
        send(.hide(target, false))
    }

    public func press(_ button: SettingButton) {
        guard let intent = button.intent(at: clock()) else { return perform(button) }
        send(intent)
    }

    /// The panes the sidebar lists: all of them, or those with a row that matches the search.
    public var panes: [SettingsPane] {
        query.isEmpty ? SettingsPane.allCases : SettingsTable.panes(matching: query)
    }

    static func muted(_ world: World) -> [MutedRow] {
        world.muted.map { MutedRow(target: $0, title: title(of: $0, in: world)) }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    /// Sessions first, then projects, each in name order.
    static func hidden(_ world: World) -> [HiddenRow] {
        world.hidden.keys.map { HiddenRow(target: $0, title: title(of: $0, in: world) + (isProject($0) == 1 ? " project" : "")) }
            .sorted { (isProject($0.target), $0.title.lowercased()) < (isProject($1.target), $1.title.lowercased()) }
    }

    static func title(of target: MuteTarget, in world: World) -> String {
        switch target {
        case .node(let id): world.nodes[id]?.name ?? id.raw
        case .project(let id): PageText.projectName(id)
        }
    }

    static func isProject(_ target: MuteTarget) -> Int {
        if case .project = target { 1 } else { 0 }
    }
}

// MARK: - Bindings for the controls

extension SettingsStore {
    /// The binding of a switch. Setting it sends `Intent.set`.
    public func bool(_ row: SettingRow) -> Binding<Bool> {
        Binding(get: { [self] in value(of: row) == .bool(true) }, set: { [self] in set(row.id, .bool($0)) })
    }

    /// The binding of a pop-up or a segmented control.
    public func choice(_ row: SettingRow) -> Binding<SettingValue> {
        Binding(get: { [self] in value(of: row) ?? .text("") }, set: { [self] in set(row.id, $0) })
    }

    /// The binding of a text value, such as a folder.
    public func text(_ row: SettingRow) -> Binding<String> {
        Binding(get: { [self] in
            guard case .text(let text)? = value(of: row) else { return "" }
            return text
        }, set: { [self] in set(row.id, .text($0)) })
    }

    public func number(_ row: SettingRow) -> Double {
        guard case .number(let number)? = value(of: row) else { return 0 }
        return number
    }
}
