import Foundation
import HaloKit

/// `halo uninstall`: reverts the three setup steps, removes the login item, the app and the link.
/// Halo's data stays unless `--purge` is passed.
enum Uninstall {
    static let bundleID = "me.sospedra.halo"
    static let loginItemKey = "general.openAtLogin"

    /// A settings file that does not parse, or a read-only one that holds Halo's changes, stops the uninstall
    /// before anything changes, so it can run again.
    /// The settings are read again after the app stops, because the app may write them while it quits.
    static func run(_ env: Environment) -> Int32 {
        guard let before = readSettings(env), writable(before, env) else { return 1 }
        let apps = env.paths.apps.filter(isHalo)
        stop(apps, env)
        guard readSettings(env) != nil, revert(env) else { return 1 }
        let removed = apps.map { remove($0, env) }.allSatisfy { $0 }
        removeLink(env)
        return removed ? 0 : 1
    }

    static func purge(_ env: Environment) -> Int32 {
        let folder = env.paths.dataFolder
        guard FileManager.default.fileExists(atPath: folder.path) else { return 0 }
        return remove(folder, env) ? 0 : 1
    }

    static func keep(_ env: Environment) -> Int32 {
        let folder = env.paths.dataFolder
        guard FileManager.default.fileExists(atPath: folder.path) else { return 0 }
        env.console.out("Kept Halo's data in \(env.paths.display(folder)). Delete that folder to remove it too.")
        return 0
    }

    // MARK: - Setup steps

    static func readSettings(_ env: Environment) -> Fields? {
        let shown = env.paths.display(env.paths.claudeSettings)
        switch JSONFile.read(env.paths.claudeSettings) {
        case .missing: return [:]
        case .object(let fields): return fields
        case .broken:
            env.console.err("\(shown) does not parse as plain JSON, so Halo cannot take its changes out. Correct the JSON, then run halo uninstall again.")
            return nil
        }
    }

    /// False, after one line that says why, when the settings hold Halo's changes and the file is read-only.
    static func writable(_ settings: Fields, _ env: Environment) -> Bool {
        let file = env.paths.claudeSettings.resolvingSymlinksInPath()
        let unchanged = ClaudeSetup.reverted(settings, HaloConfig.read(env.paths.config)) == settings
        guard !unchanged, !FileManager.default.isWritableFile(atPath: file.path) else { return true }
        let shown = env.paths.display(env.paths.claudeSettings)
        env.console.err("\(shown) is read-only, so Halo cannot take its changes out. Make it writable, then run halo uninstall again.")
        return false
    }

    /// Takes Halo's changes out in one edit, which reads the file again when another program wrote it meanwhile.
    static func revert(_ env: Environment) -> Bool {
        let file = env.paths.claudeSettings
        let config = HaloConfig.read(env.paths.config)
        let settings: Fields
        do {
            settings = try JSONFile.edit(file) { ClaudeSetup.reverted($0, config) }
        } catch {
            env.console.err("Could not write \(env.paths.display(file)): \(error.localizedDescription)")
            return false
        }
        guard ClaudeSetup.reverted(settings, config) != settings else {
            env.console.out("No setup step to revert in \(env.paths.display(file)).")
            return true
        }
        messages(settings, config, env.paths.display(file)).forEach(env.console.out)
        return true
    }

    /// One line per step that the revert changed.
    static func messages(_ settings: Fields, _ config: HaloConfig, _ file: String) -> [String] {
        let hooks = ClaudeSetup.removingHooks(from: settings, tokens: config.tokens) != settings
        let notifications = config.savedNotifications != nil && ClaudeSetup.notificationsOwned(settings)
        return [
            hooks ? "Removed Halo's hook entries from \(file)." : nil,
            tapMessage(settings, config),
            notifications ? "Restored Claude Code's notification settings." : nil,
        ].compactMap { $0 }
    }

    static func tapMessage(_ settings: Fields, _ config: HaloConfig) -> String? {
        guard ClaudeSetup.isTap(settings["statusLine"]) else { return nil }
        guard ClaudeSetup.command(of: config.savedStatusLine) != nil else { return "Removed the status line tap." }
        return "Restored your status line command."
    }

    // MARK: - App, login item and link

    static func isHalo(_ app: URL) -> Bool {
        info(app)["CFBundleIdentifier"] as? String == bundleID
    }

    static func info(_ app: URL) -> [String: Any] {
        let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist"))
        return data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
    }

    /// Asks the running app to drop its login item, then stops its launch agent and any copy still running.
    static func stop(_ apps: [URL], _ env: Environment) {
        let off = Intent.set(Setting(key: loginItemKey, value: .bool(false)))
        if (try? env.hub.send(off)) == .accepted { env.console.out("Asked Halo to remove its login item.") }
        for app in apps {
            for label in agentLabels(app) {
                _ = env.system.run(Run(program: URL(filePath: "/bin/launchctl"), arguments: ["bootout", "gui/\(getuid())/\(label)"]))
            }
            let executable = app.appending(path: "Contents/MacOS/\(info(app)["CFBundleExecutable"] as? String ?? "Halo")")
            let pattern = "^" + executable.path.replacingOccurrences(of: ".", with: "\\.") + "( |$)"
            _ = env.system.run(Run(program: URL(filePath: "/usr/bin/pkill"), arguments: ["-f", pattern]))
        }
    }

    /// The labels of the launch agents inside the bundle, which SMAppService registers.
    static func agentLabels(_ app: URL) -> [String] {
        let folder = app.appending(path: "Contents/Library/LaunchAgents")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.compactMap { file in
            let data = try? Data(contentsOf: file)
            let plist = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
            return plist?["Label"] as? String
        }.sorted()
    }

    /// Removes the link only when it points into Halo.app, so another program called halo stays.
    static func removeLink(_ env: Environment) {
        let link = env.paths.link
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return }
        guard Link.isHalo(target) else {
            env.console.out("Left \(env.paths.display(link)) in place: it points to \(target), not into Halo.app.")
            return
        }
        _ = remove(link, env)
    }

    static func remove(_ url: URL, _ env: Environment) -> Bool {
        let shown = env.paths.display(url)
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            env.console.err("Could not remove \(shown): \(error.localizedDescription)")
            return false
        }
        env.console.out("Removed \(shown).")
        return true
    }
}
