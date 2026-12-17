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
    @ObservationIgnored public let looks: any LookSource
    @ObservationIgnored private var ledger: FactsLedger

    public init(looks: any LookSource) {
        self.looks = looks
        ledger = FactsLedger(World(at: .distantPast), looks: looks)
        facts = ledger.facts
    }

    public func flag(_ key: String) -> Bool { ShellSettings.flag(key, in: world.settings) }

    public func show(_ next: World) {
        world = next
        ledger = FactsLedger(next, looks: looks)
        publishFacts()
    }

    /// The whole copy, changed in place: the graph's fields, plus Core, setup, settings, sends and mutes.
    public func apply(_ patch: WorldPatch) {
        Self.apply(patch, to: &world)
        ledger.apply(patch, to: world, looks: looks)
        publishFacts()
        ui.handle(.patch(patch))
    }

    private func publishFacts() {
        if ledger.facts != facts { facts = ledger.facts }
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
