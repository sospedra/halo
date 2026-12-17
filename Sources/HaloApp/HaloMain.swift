import AppKit
import HaloKit
import HaloUI
import SwiftUI

/// The app shell: the window with the graph, the menu bar item, and the quit that drains the core.
@main
struct HaloMain: App {
    static let windowID = "graph"
    static let settingsID = "settings"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// A copy of `general.menuBarIcon` that the scene can bind to without reading the World.
    @AppStorage(AppServices.menuBarDefault) private var menuBarShown = true

    /// AppKit reads a stray argument, such as the value after a bare `--replay-instant`, as a file to open,
    /// and a launch that opens files shows no window.
    init() {
        IconFiles.writeIfAsked(LaunchOptions(arguments: CommandLine.arguments))
        #if HALO_BENCH
        BenchProbe.runIfAsked()
        #endif
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }

    var body: some Scene {
        Window("Halo", id: Self.windowID) {
            if let shell = delegate.shell { ShellWindow(shell: shell, keys: delegate.keys) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(Metrics.window)
        .defaultLaunchBehavior(.presented)
        .commands { HaloCommands(delegate: delegate) }
        .commands { WelcomeCommands(delegate: delegate) }
        Window("Settings", id: Self.settingsID) {
            if let shell = delegate.shell {
                SettingsView(store: shell.settings)
                    .environment(\.haloTextSize, AppearanceSettings.textScale(shell.model.tables.settings))
            }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        MenuBarExtra(isInserted: $menuBarShown) {
            if let shell = delegate.shell { MenuBarWindow(shell: shell) }
        } label: {
            MenuBarIcon(model: delegate.shell?.model)
        }
        .menuBarExtraStyle(.window)
        .onChange(of: menuBarShown) { _, shown in delegate.shell?.setMenuBarIcon(shown) }
    }
}

/// The menu bar item reads the count in its own body, so it follows the World.
struct MenuBarIcon: View {
    let model: ShellModel?

    var body: some View {
        MenuBarLabel(waiting: model?.facts.waiting ?? 0)
    }
}

/// The popover of the menu bar item.
struct MenuBarWindow: View {
    let shell: Shell
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarContent(
            model: shell.model,
            requests: MenuBarRequests(board: shell.menuBoard, actions: AskActions(board: shell.menuBoard) { shell.show($0) }),
            open: { node in
                openWindow(id: HaloMain.windowID)
                shell.show(node)
            },
            settings: {
                openWindow(id: HaloMain.settingsID)
                NSApp.activate()
            },
            quit: { Shell.quitFromPerson() }
        )
        .environment(\.haloTextSize, AppearanceSettings.textScale(shell.model.tables.settings))
        .onAppear { shell.openWindow = { openWindow(id: HaloMain.windowID) } }
    }
}

@MainActor @Observable final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Made once AppKit runs, so nothing touches the app before it finishes launching.
    private(set) var shell: Shell?
    @ObservationIgnored let keys = WindowKeys()
    @ObservationIgnored private var failure: (any Error)?
    @ObservationIgnored private var status = EXIT_SUCCESS
    @ObservationIgnored private var quitting = false
    @ObservationIgnored private var termination: (any DispatchSourceSignal)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)  // a write to a closed pipe or socket returns an error, never kills Halo
        NSApp.appearance = HaloAppearance.appKit
        let options = LaunchOptions(arguments: CommandLine.arguments)
        if LaunchAgent.yields(options) { exit(0) }
        do {
            shell = try Shell(options: options)
        } catch {
            failure = error
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        termination = Self.quitOnTerminate()
        Task { await start() }
    }

    /// Closing the window keeps the core and the menu bar item alive, unless Settings says otherwise.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(shell?.model.flag(ShellSettings.keepRunning) ?? true)
    }

    /// launchd stops an agent with SIGTERM. Halo then quits the way chart 10 drains, as for ⌘Q.
    private static func quitOnTerminate() -> any DispatchSourceSignal {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { Shell.quit() }
        source.resume()
        return source
    }

    private func start() async {
        do {
            guard let shell else { throw failure ?? CocoaError(.featureUnsupported) }
            try await shell.start()
        } catch {
            Console.error("Halo could not start: \(error)")
            status = EXIT_FAILURE
            Shell.quit()
        }
    }

    /// A start that failed exits with a failure status, so launchd's KeepAlive starts Halo again.
    func applicationWillTerminate(_ notification: Notification) {
        if status != EXIT_SUCCESS { exit(status) }
    }

    /// A quit first asks while a session runs (round 1, item 5). Then the core drains: chart 10 gives
    /// notifications back, flushes the store and saves a snapshot.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shell else { return .terminateNow }
        guard !quitting else { return .terminateLater }
        let answer = QuitDialog.answer(for: shell)
        guard answer.quits else { return .terminateCancel }
        quitting = true
        Task {
            await shell.quit(with: answer)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
