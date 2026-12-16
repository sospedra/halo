import AppKit
import HaloKit
import HaloUI

/// One run of the app: the core, the graph scene it feeds, and the script of `--snapshot` and `--quit-after`.
@MainActor final class Shell {
    /// How long a snapshot without `--quit-after` waits after load, so the layout places the nodes.
    static let settle: Duration = .seconds(2)

    let options: LaunchOptions
    let scene: GraphScene
    private let launchedAt = ContinuousClock.now
    private var core: Core?

    init(options: LaunchOptions) {
        self.options = options
        scene = GraphScene(size: Metrics.window, looks: ChartLooks())
    }

    /// Restores the World, starts the providers, shows the World, then follows its patches.
    func start() async throws {
        let core = try Core.make(options)
        self.core = core
        try await core.runtime.start()
        let feed = HubFeed(scene: scene, hub: core.hub)
        await feed.load()
        Task { await feed.follow() }
        Task { await runScript() }
    }

    func stop() async {
        guard let core else { return }
        self.core = nil
        await core.stop()
    }

    /// The snapshot waits for the quit when there is one, so it shows the most of the replay.
    private func runScript() async {
        guard options.snapshot != nil || options.quitAfter != nil else { return }
        let moment = options.quitAfter.map { launchedAt + $0 } ?? .now + Self.settle
        try? await Task.sleep(until: moment, clock: .continuous)
        if let file = options.snapshot { writeSnapshot(to: file) }
        if options.quitAfter != nil { Self.quit() }
    }

    /// Asks AppKit to quit from the run loop. Inside a main-actor job, the drain that follows
    /// `terminateLater` could never run, because the main queue does not reenter.
    static func quit() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    private func writeSnapshot(to file: URL) {
        do {
            try WindowSnapshot.write(scene: scene, to: file)
        } catch {
            Console.error("Halo could not write the snapshot \(file.path): \(error)")
        }
    }
}

enum Console {
    static func error(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}
