import AppKit
import HaloKit
import HaloUI
import SwiftUI

/// The app menus. Each command of the KeyMap has one item that shows its current key,
/// and runs the command as its key would.
struct HaloCommands: Commands {
    let delegate: AppDelegate

    var body: some Commands {
        CommandGroup(replacing: .appSettings) { MenuSections(delegate: delegate, sections: AppMenus.app) }
        CommandGroup(replacing: .appVisibility) { VisibilityItems() }
        CommandGroup(replacing: .newItem) { NewSessionItem(delegate: delegate) }
        CommandGroup(before: .toolbar) {
            MenuSections(delegate: delegate, sections: AppMenus.view)
            Divider()
        }
        CommandMenu("Go") { MenuSections(delegate: delegate, sections: AppMenus.go) }
        CommandMenu("Node") { MenuSections(delegate: delegate, sections: AppMenus.node) }
        CommandMenu("History") { MenuSections(delegate: delegate, sections: AppMenus.history) }
        CommandGroup(before: .windowList) {
            MenuSections(delegate: delegate, sections: AppMenus.window)
            Divider()
        }
        CommandGroup(after: .help) { MenuSections(delegate: delegate, sections: AppMenus.help) }
    }
}

/// Sections of items between dividers. The body reads the KeyMap, so a new key shows at once.
struct MenuSections: View {
    let delegate: AppDelegate
    let sections: [[KeyCommand]]
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let keyMap = delegate.shell?.settings.keyMap ?? .standard
        ForEach(Array(AppMenus.items(sections, keyMap).enumerated()), id: \.offset) { index, items in
            if index > 0 { Divider() }
            ForEach(items) { item in
                Button(item.title) { run(item.command) }
                    .keyboardShortcut(item.shortcut)
            }
        }
    }

    /// A key that another window did not use reaches the menus too. Only the graph window's own keys,
    /// Settings and the keys of any app act from there. A click acts from anywhere.
    private func run(_ command: KeyCommand) {
        guard let shell = delegate.shell else { return }
        if command == .settings { return openWindow(id: HaloMain.settingsID) }
        let fromKey = NSApp.currentEvent?.type == .keyDown
        let graphKey = NSApp.keyWindow === shell.scene.view?.window
        guard !fromKey || graphKey || command.spec.scope == .anyApp else { return }
        shell.perform(command)
    }
}

/// File › New session…. The Keyboard table gives it no key, so the item shows none.
struct NewSessionItem: View {
    let delegate: AppDelegate

    var body: some View {
        Button(PaletteModel.newSessionTitle) { delegate.shell?.showNewSession() }
    }
}

/// Hide, Hide others and Show all. ⌥⌘H belongs to K28, so Hide others has no key.
struct VisibilityItems: View {
    var body: some View {
        Button("Hide Halo") { NSApp.hide(nil) }.keyboardShortcut("h")
        Button("Hide others") { NSApp.hideOtherApplications(nil) }
        Button("Show all") { NSApp.unhideAllApplications(nil) }
    }
}

// MARK: - The shell's keys

extension Shell {
    /// Points the router, Settings, the request panel, the new session sheet and the keys of any app at this window.
    func wireKeys() {
        newSession.capabilities = { [core] in core.capabilities }
        newSession.close = { [weak self] in self?.handle(.newSession(false)) }
        settings.send = { [weak self] intent in self?.send(intent) }
        settings.perform = { [weak self] button in self?.press(button) }
        router.keyMap = { [weak self] in self?.settings.keyMap ?? .standard }
        var actions = KeyActions()
        actions.settings = { [weak self] in self?.openSettings() }
        actions.zoom = { [weak self] factor in self?.zoom(by: factor) }
        actions.anyApp = { [weak self] command in self?.anyApp(command) }
        actions.history = { [weak self] command in self?.history.perform(command) ?? false }
        router.actions = actions
        requestPanel.keyMap = { [weak self] in self?.settings.keyMap ?? .standard }
        requestPanel.inspect = { [weak self] node in self?.show(node) }
        globalKeys = GlobalKeys { [weak self] command in self?.anyApp(command) }
    }

    /// K28 shows Halo. K29 shows the newest request in its panel.
    func anyApp(_ command: KeyCommand) {
        switch command {
        case .showHalo: show(nil)
        case .newestRequest: requestPanel.showNewest()
        default: perform(command)
        }
    }

    /// The keys of any app follow every change of the KeyMap, also the ones Settings shows before the World confirms.
    func followKeys() {
        withObservationTracking {
            _ = settings.keyMap
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.globalKeys?.apply(self.settings.keyMap)
                self.followKeys()
            }
        }
    }

    /// K7: zooms around the middle of the window.
    func zoom(by factor: CGFloat) {
        scene.zoom(by: factor, at: scene.pose.center)
    }

    var overlayActions: OverlayActions {
        var actions = OverlayActions()
        actions.close = { [weak self] in self?.perform(.close) }
        actions.customize = { [weak self] in self?.customize() }
        actions.pick = { [weak self] item in self?.pick(item) }
        actions.filtered = { [weak self] in self?.scene.projectFilter }
        return actions
    }

    /// Customize on the shortcuts sheet: Settings at the Shortcuts pane.
    func customize() {
        perform(.close)
        settings.query = ""
        settings.pane = .shortcuts
        openSettings()
    }

    /// A result of the search palette or the project filter.
    func pick(_ item: PaletteItem) {
        perform(.close)
        switch item {
        case .node(let id, _, _): handle(.click(id))
        case .command(let command): perform(command)
        case .project(let project, _): filter(project)
        case .allProjects: filter(nil)
        case .newSession: handle(.newSession(true))
        }
    }

    /// File › New session…: the window comes to the front with the sheet open.
    func showNewSession() {
        show(nil)
        handle(.newSession(true))
    }

    /// K5: the filter dims every other project to 25% on the live and the replayed graph, and the camera fits
    /// the project. Nil shows every project again.
    func filter(_ project: ProjectID?) {
        scene.projectFilter = project
        history.scene.projectFilter = project
        if let project { fit(project) }
    }

    /// K5: the camera fits one project's nodes, and leaves fit so new nodes elsewhere do not pull it away.
    func fit(_ project: ProjectID) {
        let points = model.world.nodes.values.filter { $0.project == project }.compactMap { scene.position(of: $0.id) }
        guard let first = points.first else { return }
        let bounds = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        handle(.camera)
        scene.move(to: CameraPlan.fit(bounds, in: scene.size, inset: inspectorInset))
    }

    /// A Settings button the app runs itself.
    func press(_ button: SettingButton) {
        switch button {
        case .runSetup:
            openWindow()
            handle(.onboarding(1))
        case .openDataFolder:
            NSWorkspace.shared.open(core.place.folder)
        case .exportDiagnostics:
            exportDiagnostics()
        default:
            break
        }
    }
}
