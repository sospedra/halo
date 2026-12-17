import AppKit
import HaloKit
import HaloSystem
import HaloUI

/// The running apps of this Mac, for the terminal bridges.
struct WorkspaceApps: RunningApps {
    /// Only an app with a Dock icon counts. A helper of an editor and the server of a terminal do not.
    func bundle(of pid: Int32) -> String? {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return nil }
        return app.bundleIdentifier
    }

    /// Halo hands its place at the front to the app, which macOS asks of the app that is active.
    func activate(_ bundle: String) async -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return false }
        await MainActor.run { NSApp.yieldActivation(to: app) }
        return app.activate()
    }
}

extension NodeMenu {
    /// Focus terminal. For a session with no terminal the item is disabled and shows the reason below its title.
    static func focusItem(for node: NodeID, in world: World, _ focus: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = MenuAction.item(TerminalFocus.title, focus)
        guard let reason = TerminalFocus.blocked(node, in: world) else { return item }
        item.action = nil
        item.subtitle = reason
        return item
    }
}
