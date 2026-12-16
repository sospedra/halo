import AppKit
import HaloKit
import HaloUI
import ServiceManagement
import Sparkle

/// What the app does for the settings of § Settings › General and Updates: the Dock icon and its badge,
/// the one way in, the login item and the update check.
@MainActor final class AppServices {
    /// Defaults keys hold no dot: AppStorage watches them through key-value observing, which reads a dot as a path.
    static let menuBarDefault = "menuBarIcon"
    static let inspectorWidthDefault = "inspectorWidth"

    private let options: LaunchOptions
    private var updater: SPUStandardUpdaterController?
    private var badge: Int?

    init(options: LaunchOptions) {
        self.options = options
    }

    /// The login item and updates belong to an installed copy only: never to dev, replay or test runs.
    var isInstalled: Bool {
        guard !options.dev, options.replay == nil else { return false }
        let app = Bundle.main.bundleURL.path
        return app.hasPrefix("/Applications/") || app.hasPrefix(URL.homeDirectory.appending(path: "Applications").path + "/")
    }

    func start(model: ShellModel, hub: any Hub) {
        showDockIcon(model.flag(ShellSettings.dockIcon))
        mirrorMenuBarIcon(model)
        showBadge(model.facts.waiting)
        guard isInstalled else { return }
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        LoginItem.set(model.flag(ShellSettings.openAtLogin))
    }

    func react(to patch: WorldPatch, model: ShellModel, hub: any Hub) {
        showBadge(model.facts.waiting)
        let changed = Set(patch.settings.keys)
        guard !changed.isEmpty else { return }
        if let fix = ShellSettings.oneWayIn(model.world.settings, changed: changed) {
            Task { _ = await hub.send(.set(fix), from: Shell.window) }
        }
        if changed.contains(ShellSettings.dockIcon) { showDockIcon(model.flag(ShellSettings.dockIcon)) }
        if changed.contains(ShellSettings.menuBarIcon) { mirrorMenuBarIcon(model) }
        if changed.contains(ShellSettings.openAtLogin), isInstalled { LoginItem.set(model.flag(ShellSettings.openAtLogin)) }
        if changed.contains(ShellSettings.checkNow), patch.settings[ShellSettings.checkNow] == .bool(true) { updater?.checkForUpdates(nil) }
    }

    /// The menu bar item binds to a defaults copy of the setting.
    private func mirrorMenuBarIcon(_ model: ShellModel) {
        let shown = model.flag(ShellSettings.menuBarIcon)
        guard UserDefaults.standard.object(forKey: Self.menuBarDefault) as? Bool != shown else { return }
        UserDefaults.standard.set(shown, forKey: Self.menuBarDefault)
    }

    /// The Dock badge counts the nodes that need you.
    private func showBadge(_ waiting: Int) {
        guard waiting != badge else { return }
        badge = waiting
        NSApp.dockTile.badgeLabel = waiting > 0 ? "\(waiting)" : nil
    }

    private func showDockIcon(_ on: Bool) {
        NSApp.setActivationPolicy(on ? .regular : .accessory)
    }
}

/// Open at login through SMAppService.
enum LoginItem {
    static func set(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on, service.status != .enabled { try service.register() }
            if !on, service.status == .enabled { try service.unregister() }
        } catch {
            Console.error("Halo could not change its login item: \(error)")
        }
    }
}
