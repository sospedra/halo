import Foundation
import HaloClaudeCode
import HaloFixtures
import HaloKit
import HaloRuntime
import HaloSystem
import HaloUI

extension SQLiteStore: Journal {}

/// The core of one run: the runtime on its parts, the hub every surface reads, and the services around it.
/// This is the only place that names the providers and the system adapters.
@MainActor final class Core {
    let runtime: Runtime
    let hub: LocalHub
    let place: DataPlace
    let options: LaunchOptions
    /// The notifier chain of a bundled run: router, then answers, then the system.
    let router: NoticeRouter?
    /// Chart 13's work: listing the setup steps and applying the approved ones.
    let setup: SetupWork
    let answers: AnsweringNotifier?
    let system: UserNotifier?
    /// Each provider's answer to a start, for the new session sheet.
    let startAnswers: AsyncStream<CommandResult>
    /// The processes of each end command that Halo could not stop, for the notice in the window.
    let endFailures: AsyncStream<[ProcessMark]>
    /// The hook port of this run, as config.json names it. Nil in a replay, which serves no hooks.
    let hookPort: UInt16?
    private let registry: ProviderRegistry
    private let tracker: DarwinProcessTracker?
    private var socket: HubSocket?
    private var services: [Task<Void, Never>] = []

    init(_ options: LaunchOptions) throws {
        let place = DataPlace.of(options)
        let (startAnswers, heard) = AsyncStream<CommandResult>.makeStream()
        let (endFailures, failed) = AsyncStream<[ProcessMark]>.makeStream()
        let claude = options.replay == nil ? Self.claudeOptions(options, place) : nil
        let watched = Self.providers(options, claude).map { provider -> any AgentProvider in
            StartWatch(base: provider) { heard.yield($0) }
        }
        let registry = ProviderRegistry(watched)
        let system = Self.systemNotifier(options)
        let answers = system.map { AnsweringNotifier($0) }
        let router = answers.map { NoticeRouter($0) }
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: try SQLiteStore(at: place.database), scheduler: SystemScheduler())
        parts.providers = registry
        parts.terminals = options.replay == nil ? Terminals.bridges(probe: TerminalProbe(apps: WorkspaceApps())) : []
        if let router { parts.notifier = router }
        if options.replay == nil { Self.wireProcesses(&parts) { failed.yield($0) } }
        runtime = Runtime(parts)
        hub = LocalHub(runtime)
        setup = SetupWork(runtime: runtime)
        self.place = place
        self.options = options
        self.system = system
        self.answers = answers
        self.router = router
        self.startAnswers = startAnswers
        self.endFailures = endFailures
        self.registry = registry
        hookPort = claude?.port
        tracker = options.replay == nil ? DarwinProcessTracker { registry.owner(of: $0) != nil } : nil
    }

    /// Only a live run stops processes and checks them at launch. The PIDs of a replay belong to other programs.
    /// No chart keeps an end that failed, so the window hears it here, as it hears the answer to a start.
    private static func wireProcesses(_ parts: inout Runtime.Parts, failed: @escaping @Sendable ([ProcessMark]) -> Void) {
        let ender = ProcessEnder()
        parts.endProcesses = { marks in
            let stopped = await ender.end(marks)
            if !stopped { failed(marks) }
            return stopped
        }
        parts.isRunning = { ender.isRunning($0) }
    }

    /// A replay runs on FixtureProvider alone. Every other run reads Claude Code, hookless until a setup step is approved.
    private static func providers(_ options: LaunchOptions, _ claude: ClaudeCodeOptions?) -> [any AgentProvider] {
        if let log = options.replay { return [FixtureProvider(log: log, speed: options.speed)] }
        return claude.map { [ClaudeCodeProvider(options: $0)] } ?? []
    }

    /// The provider's options from config.json. A config.json that does not parse stays as it is, and the run
    /// uses new values in memory.
    private static func claudeOptions(_ options: LaunchOptions, _ place: DataPlace) -> ClaudeCodeOptions {
        let loaded = AppConfig.load(from: place.config, dev: options.dev)
        if let problem = loaded.problem {
            Console.error("Halo runs on values in memory and left config.json as it is: \(problem)")
        }
        TapPlace.current = TapPlace(helper: HelperCommand.url(), dataFolder: place.folder)
        var paths = ClaudePaths.standard(home: .homeDirectory)
        paths.offsetsFile = place.offsets
        let port = options.dev ? AppConfig.devPort : loaded.config.port
        var claude = ClaudeCodeOptions(paths: paths, port: port, token: loaded.config.token)
        claude.retiredTokens = loaded.config.retired ?? []
        return claude
    }

    /// What the providers can do now. The new session sheet offers Start only when one of them starts sessions.
    var capabilities: Capabilities {
        registry.all.reduce([]) { $0.union($1.capabilities) }
    }

    /// The notification center needs an app bundle. A replay posts nothing.
    private static func systemNotifier(_ options: LaunchOptions) -> UserNotifier? {
        guard options.replay == nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return UserNotifier.system()
    }

    /// Restores the World, then starts the processes, the readings and the hub socket of a live run.
    /// It asks macOS for no permission: notifications ask on step 3 of the onboarding, or at the first notice.
    func start() async throws {
        try await runtime.start()
        services.append(Task { [setup] in await setup.run() })
        guard options.replay == nil else { return }
        startServices()
    }

    private func startServices() {
        let runtime = runtime
        if let tracker { services.append(Task { await ProcessFeed(runtime: runtime, tracker: tracker).run() }) }
        let readings = Readings(source: Git()) { await runtime.feed($0) }
        let patches = runtime.patches()
        services.append(Task { await readings.run(world: await runtime.world, patches: patches) })
        let finder = TerminalFinder(bridges: runtime.parts.terminals) { await runtime.feed($0) }
        let changes = runtime.patches()
        services.append(Task { await finder.run(world: await runtime.world, patches: changes) })
        let socket = HubSocket(hub: hub, path: place.folder.appending(path: "hub.sock").path)
        do {
            try socket.start()
            self.socket = socket
        } catch {
            Console.error("Halo could not serve hub.sock: \(error)")
        }
    }

    /// Drains the runtime the way chart 10 quits, stops the services, then removes a temporary data folder.
    func stop() async {
        for service in services { service.cancel() }
        tracker?.stop()
        socket?.stop()
        await runtime.stop()
        place.clean()
    }
}
