import Foundation
import HaloKit
import SwiftUI

/// The settings the shell reads, with their defaults from § Settings.
public enum ShellSettings {
    public static let menuBarIcon = "general.menuBarIcon"
    public static let dockIcon = "general.dockIcon"
    public static let openAtLogin = "general.openAtLogin"
    public static let keepRunning = "general.keepRunning"
    public static let checkNow = "updates.checkNow"

    public static func flag(_ key: String, in settings: [String: SettingValue]) -> Bool {
        guard case .bool(let on) = settings[key] else { return true }
        return on
    }

    /// Halo always keeps one way in: the setting that turns the last of the Dock icon and the menu bar item
    /// off turns the other one back on. `changed` holds the keys a patch set.
    public static func oneWayIn(_ settings: [String: SettingValue], changed: Set<String>) -> Setting? {
        guard !flag(menuBarIcon, in: settings), !flag(dockIcon, in: settings) else { return nil }
        let other = changed.contains(menuBarIcon) ? dockIcon : menuBarIcon
        return Setting(key: other, value: .bool(true))
    }
}

/// The window's copy of the World and the UI chart. Views read it. Only the feed and the window's events change it.
@MainActor @Observable public final class ShellModel {
    public private(set) var world = World(at: .distantPast)
    public private(set) var ui = UIMachine()
    /// What the toolbar and the menu bar show about the World. It follows each patch, and it changes only when
    /// a fact changed, so a view that reads it draws again only then.
    public private(set) var facts: WorldFacts
    /// What the usage capsule shows. It changes only when a figure on the capsule changed, so the capsule and
    /// the toolbar around it lay out again only then, not at each patch.
    public private(set) var usage = UsageSummary()
    /// Counts the patches that changed a small table of the World. `tables` reads it.
    private var tablesRevision = 0
    @ObservationIgnored public let looks: any LookSource
    @ObservationIgnored private var ledger: FactsLedger
    /// Core's settings as the patches gave them, and the person's choices that no patch confirmed yet.
    @ObservationIgnored private var stored: [String: SettingValue] = [:]
    @ObservationIgnored private var choices = SettingChoices()

    public init(looks: any LookSource) {
        self.looks = looks
        ledger = FactsLedger(World(at: .distantPast), looks: looks)
        facts = ledger.facts
    }

    public func flag(_ key: String) -> Bool { ShellSettings.flag(key, in: world.settings) }

    /// The World for chrome that reads only its small tables: settings, setup steps, providers, notices, Core,
    /// the muted, hidden and parked sets, and the names of hidden sessions. A view that reads it draws again
    /// when a patch changed one of those, and not at each patch. Never read a node of another kind from it.
    public var tables: World {
        _ = tablesRevision
        return _world
    }

    static func changesTables(_ patch: WorldPatch, of world: World) -> Bool {
        if !patch.settings.isEmpty || !patch.setup.isEmpty || !patch.setupReasons.isEmpty { return true }
        if patch.hidden != nil || patch.parked != nil || patch.muted != nil || patch.core != nil { return true }
        if !patch.providers.isEmpty || !patch.notices.isEmpty { return true }
        guard !world.hidden.isEmpty else { return false }
        return patch.nodes.contains { world.hidden[.node($0.id)] != nil } || patch.removedNodes.contains { world.hidden[.node($0)] != nil }
    }

    public func show(_ next: World) {
        var shown = next
        shown.settings = settle(next.settings, over: next.settings)
        world = shown
        ledger = FactsLedger(shown, looks: looks)
        publishFacts()
        publishUsage()
        tablesRevision += 1
    }

    /// The whole copy, changed in place: the graph's fields, plus Core, setup, settings, sends, mutes,
    /// and the hidden and parked sets.
    public func apply(_ patch: WorldPatch) {
        Self.apply(patch, to: &world)
        if !patch.settings.isEmpty { world.settings = settle(patch.settings, over: stored.merging(patch.settings) { _, new in new }) }
        ledger.apply(patch, to: world, looks: looks)
        publishFacts()
        if UsageSummary.reads(patch) { publishUsage() }
        if Self.changesTables(patch, of: world) { tablesRevision += 1 }
        var next = ui
        next.handle(.patch(patch))
        if next != ui { ui = next }
    }

    private func publishFacts() {
        if ledger.facts != facts { facts = ledger.facts }
    }

    private func publishUsage() {
        let next = UsageSummary.make(world, now: Date())
        if next != usage { usage = next }
    }

    /// The usage capsule at a time, such as each minute of its clock. The view that calls this reads `usage`
    /// alone, so it draws again when a figure changed and not when any other part of the World did.
    public func usage(at now: Date, options: UsageSummary.Options = UsageSummary.Options()) -> UsageSummary {
        _ = usage
        return UsageSummary.make(_world, now: now, options: options)
    }

    /// A setting the person chose in this window. Every surface that reads the World shows it at once,
    /// and the patch that carries it confirms it.
    public func choose(_ setting: Setting) {
        guard world.settings[setting.key] != setting.value else { return }
        choices.choose(setting)
        world.settings[setting.key] = setting.value
        tablesRevision += 1
    }

    /// The patch as the window shows it: a setting with a choice that waits for its patch keeps the chosen value.
    public func shown(_ patch: WorldPatch) -> WorldPatch {
        guard !choices.isEmpty, !patch.settings.isEmpty else { return patch }
        var next = patch
        next.settings = choices.shown(over: patch.settings).filter { patch.settings[$0.key] != nil }
        return next
    }

    /// True while the person's choice of this setting waits for its patch. Until then the rest of the World,
    /// such as chart 13's state of a setup step, is older than the choice.
    public func awaitsPatch(_ key: String) -> Bool { choices.holds(key) }

    /// Core refused the setting, so the surfaces show the stored value again.
    public func refuse(_ setting: Setting) {
        guard choices.drop(setting) else { return }
        world.settings = choices.shown(over: stored)
        tablesRevision += 1
    }

    /// Takes Core's settings with the values that arrived, and returns what the window shows.
    private func settle(_ arrived: [String: SettingValue], over next: [String: SettingValue]) -> [String: SettingValue] {
        stored = next
        choices.confirm(arrived)
        return choices.isEmpty ? next : choices.shown(over: next)
    }

    @discardableResult
    public func handle(_ event: UIEvent) -> Bool {
        let before = ui
        ui.handle(event)
        return ui != before
    }

    public func update(_ map: FocusMap) {
        ui.update(map)
    }

    static func apply(_ patch: WorldPatch, to next: inout World) {
        applyGraph(patch, to: &next)
        if let core = patch.core { next.core = core }
        next.setup.merge(patch.setup) { _, new in new }
        next.setupReasons.merge(patch.setupReasons) { _, new in new }
        next.settings.merge(patch.settings) { _, new in new }
        for send in patch.sends { next.sends[send.id] = send }
        for id in patch.removedSends { next.sends[id] = nil }
        if let muted = patch.muted { next.muted = muted }
        if let hidden = patch.hidden { next.hidden = hidden }
        if let parked = patch.parked { next.parked = parked }
    }

    /// The fields `World.applying` sets, here with no copy of the World: a patch costs what it holds.
    static func applyGraph(_ patch: WorldPatch, to next: inout World) {
        next.at = patch.at
        for node in patch.nodes { next.nodes[node.id] = node }
        for edge in patch.edges { next.edges[edge.id] = edge }
        for permission in patch.permissions { next.permissions[permission.id] = permission }
        for id in patch.removedNodes { next.nodes[id] = nil }
        for id in patch.removedEdges { next.edges[id] = nil }
        for id in patch.removedPermissions { next.permissions[id] = nil }
        if let usage = patch.usage { next.usage = usage }
        next.colors.merge(patch.colors) { _, new in new }
        next.providers.merge(patch.providers) { _, new in new }
        next.notices.merge(patch.notices) { _, new in new }
    }
}

/// Where the camera goes while the inspector covers the right of the window. The scene's own fit and zoom
/// center on the whole window. These poses center on the space the panel leaves.
public enum CameraPlan {
    /// Fits the graph into the window less `inset` points on the right.
    public static func fit(_ bounds: CGRect, in size: CGSize, inset: CGFloat) -> CameraPose {
        let visible = CGSize(width: max(1, size.width - inset), height: size.height)
        let pose = CameraPose.fit(bounds, in: visible)
        return CameraPose(center: CGPoint(x: pose.center.x + inset / 2 / pose.zoom, y: pose.center.y), zoom: pose.zoom)
    }

    /// Keeps the zoom and puts the point in the middle of the space left of the panel.
    public static func center(_ point: CGPoint, zoom: CGFloat, inset: CGFloat) -> CameraPose {
        CameraPose(center: CGPoint(x: point.x + inset / 2 / zoom, y: point.y), zoom: zoom)
    }
}
