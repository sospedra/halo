import Foundation
import HaloClaudeCode
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem

extension SQLiteStore: Journal {}

/// The core of one run: the runtime on its parts, and the hub that every surface reads.
/// This is the only place that names the providers and the system adapters.
struct Core {
    let runtime: Runtime
    let hub: LocalHub
    let place: DataPlace

    static func make(_ options: LaunchOptions) throws -> Core {
        let place = DataPlace.of(options)
        let store = try SQLiteStore(at: place.database)
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: store, scheduler: SystemScheduler())
        parts.providers = ProviderRegistry(try providers(options, place))
        parts.terminals = options.replay == nil ? AppleTerminals.bridges() : []
        if let notifier = notifier(options) { parts.notifier = notifier }
        let runtime = Runtime(parts)
        return Core(runtime: runtime, hub: LocalHub(runtime), place: place)
    }

    /// A replay runs on FixtureProvider alone. Every other run reads Claude Code, hookless until a setup step is approved.
    private static func providers(_ options: LaunchOptions, _ place: DataPlace) throws -> [any AgentProvider] {
        if let log = options.replay { return [FixtureProvider(log: log, speed: .times(10))] }
        let config = try AppConfig.load(from: place.config)
        var paths = ClaudePaths.standard(home: .homeDirectory)
        paths.offsetsFile = place.offsets
        let port = options.dev ? AppConfig.devPort : config.port
        return [ClaudeCodeProvider(options: ClaudeCodeOptions(paths: paths, port: port, token: config.token))]
    }

    /// The notification center needs an app bundle. A replay posts nothing.
    private static func notifier(_ options: LaunchOptions) -> (any Notifier)? {
        guard options.replay == nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return UserNotifier.system()
    }

    /// Drains the runtime the way chart 10 quits, then removes a temporary data folder.
    func stop() async {
        await runtime.stop()
        place.clean()
    }
}
