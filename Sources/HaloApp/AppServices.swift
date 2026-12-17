import AppKit
import HaloKit
import HaloUI
import Sparkle

/// What the app does for the settings of § Settings › General, Updates and Advanced: the Dock icon and its badge,
/// the one way in, the login item, updates, and the hook port and token in config.json.
@MainActor final class AppServices {
    /// Defaults keys hold no dot: AppStorage watches them through key-value observing, which reads a dot as a path.
    static let menuBarDefault = "menuBarIcon"
    static let inspectorWidthDefault = "inspectorWidth"

    private let options: LaunchOptions
    private let config: URL
    private var updater: SPUStandardUpdaterController?
    private var seen = SeenSettings()
    private let channels = UpdateChannels()
    private var badge: Int?

    init(options: LaunchOptions, config: URL) {
        self.options = options
        self.config = config
    }

    /// The login item and updates belong to an installed copy only: never to dev, replay or test runs.
    var isInstalled: Bool {
        guard !options.dev, options.replay == nil else { return false }
        let app = Bundle.main.bundleURL.path
        return app.hasPrefix("/Applications/") || app.hasPrefix(URL.homeDirectory.appending(path: "Applications").path + "/")
    }

    func start(model: ShellModel, hub: any Hub) {
        seen = SeenSettings(model.world.settings)
        showDockIcon(model.flag(ShellSettings.dockIcon))
        mirrorMenuBarIcon(model)
        showBadge(model.facts.waiting)
        guard isInstalled else { return }
        channels.channels = ShellSettings.updates(model.world.settings).channels
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: channels, userDriverDelegate: nil)
        followUpdates(model)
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
        if changed.contains(ShellSettings.install) || changed.contains(ShellSettings.channel) { followUpdates(model) }
        if seen.fresh(ShellSettings.checkNow, in: patch).map(ShellSettings.asks) == true { updater?.checkForUpdates(nil) }
        followAddress(patch, model: model)
    }

    /// Advanced › Port and New token. The hook server and the hooks keep the address they started with,
    /// so a change applies at the next launch, where the hooks step asks to be applied again.
    private func followAddress(_ patch: WorldPatch, model: ShellModel) {
        if seen.fresh(ShellSettings.port, in: patch) != nil, let port = ShellSettings.hookPort(model.world.settings) {
            saveConfig { $0.port = port }
        }
        if seen.fresh(ShellSettings.newToken, in: patch).map(ShellSettings.asks) == true {
            saveConfig { $0.renew() }
        }
    }

    /// A config.json that does not parse is never written: the change is refused, and the reason goes to the log.
    private func saveConfig(_ change: (inout AppConfig) -> Void) {
        guard options.replay == nil else { return }
        var saved = AppConfig.load(from: config, dev: options.dev).config
        change(&saved)
        do {
            try saved.save(to: config)
        } catch {
            Console.error("Halo could not save config.json: \(error.localizedDescription)")
        }
    }

    /// Updates › Install updates and Channel.
    private func followUpdates(_ model: ShellModel) {
        let policy = ShellSettings.updates(model.world.settings)
        channels.channels = policy.channels
        updater?.updater.automaticallyDownloadsUpdates = policy.automatic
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

/// Open at login through SMAppService: the launch agent of Onboarding.swift.
enum LoginItem {
    static func set(_ on: Bool) {
        LaunchAgent.set(on)
    }
}

/// Sparkle asks which appcast channels it may offer: "beta" on the beta channel, none on stable.
final class UpdateChannels: NSObject, SPUUpdaterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var allowed: Set<String> = []

    var channels: Set<String> {
        get { lock.withLock { allowed } }
        set { lock.withLock { allowed = newValue } }
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> { channels }
}
