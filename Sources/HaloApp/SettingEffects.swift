import AppKit
import HaloKit
import HaloRuntime
import HaloUI

/// What the app does for the settings that act outside the core: the view the window opens on, the sound
/// of notices and the diagnostics export. AppServices does the Dock, the menu bar item, the login item,
/// updates and the hook address in config.json.
extension Shell {
    /// At launch, once the World loaded.
    func applySettingsAtLaunch() {
        if let event = ShellSettings.opening(model.world.settings) { handle(event) }
        playSound()
    }

    /// One patch from the core.
    func applySettings(_ patch: WorldPatch) {
        if patch.settings[ShellSettings.sound] != nil { playSound() }
    }

    private func playSound() {
        let on = ShellSettings.flag(ShellSettings.sound, in: model.world.settings)
        guard let system = core.system else { return }
        Task { await system.playsSound(on) }
    }

    /// Privacy › Export diagnostics: a text file in Downloads with no command, path or message text, shown in Finder.
    func exportDiagnostics() {
        let hub = core.hub
        Task {
            let report = Diagnostics.report(await hub.world(), checks: await hub.health(), about: Self.about)
            let file = Self.diagnosticsFile(at: Date())
            do {
                try Data(report.utf8).write(to: file, options: .atomic)
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } catch {
                Console.error("Halo could not write \(file.lastPathComponent): \(error)")
            }
        }
    }

    static var about: Diagnostics.About {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return Diagnostics.About(version: version, system: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    static func diagnosticsFile(at moment: Date) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return URL.downloadsDirectory.appending(path: "Halo diagnostics \(formatter.string(from: moment)).txt")
    }
}
