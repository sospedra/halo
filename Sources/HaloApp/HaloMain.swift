import AppKit
import HaloUI
import SwiftUI

/// The app shell: the composition root, the window with the graph, and the quit that drains the core.
@main
struct HaloMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Halo", id: "graph") {
            GraphView(scene: delegate.shell.scene)
                .frame(minWidth: Metrics.minimumWindow.width, minHeight: Metrics.minimumWindow.height)
        }
        .defaultSize(Metrics.window)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let shell = Shell(options: LaunchOptions(arguments: CommandLine.arguments))
    private var quitting = false
    private var termination: (any DispatchSourceSignal)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        termination = Self.quitOnTerminate()
        Task { await start() }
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
            try await shell.start()
        } catch {
            Console.error("Halo could not start: \(error)")
            Shell.quit()
        }
    }

    /// The core drains first: chart 10 flushes the store and saves a snapshot.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting else { return .terminateLater }
        quitting = true
        Task {
            await shell.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
