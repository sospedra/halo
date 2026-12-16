import AppKit
import HaloKit
import HaloUI
import Observation

/// One run of the app: the core, and the window's controllers around the UI chart.
/// Every click, key and panel change goes through `handle`, so chart 12 owns the view state,
/// and `reconcile` makes the scene, the inspector and Quick Look follow it.
@MainActor final class Shell {
    /// How long a snapshot without `--quit-after` waits after load, so the layout places the nodes.
    static let settle: Duration = .seconds(2)
    static let window = SurfaceID("window")
    static let menuBar = SurfaceID("menubar")
    static let notification = SurfaceID("notification")

    let options: LaunchOptions
    let core: Core
    let scene: GraphScene
    let model: ShellModel
    let inspector: InspectorController
    let board: AskBoard
    let menuBoard: AskBoard
    let quickLook: QuickLook
    let quickLookPanel = SystemQuickLookPanel()
    let camera: CameraDirector
    let services: AppServices
    /// Opens the window from outside a view, such as a notification or the menu bar. The views set it.
    var openWindow: () -> Void = {}
    private let launchedAt = ContinuousClock.now
    private var tasks: [Task<Void, Never>] = []

    init(options: LaunchOptions) throws {
        self.options = options
        core = try Core(options)
        let looks = ShellLooks()
        scene = GraphScene(size: Metrics.window, looks: looks)
        model = ShellModel(looks: looks)
        inspector = InspectorController(hub: core.hub)
        board = AskBoard(looks: looks)
        menuBoard = AskBoard(looks: looks)
        quickLook = QuickLook(hub: core.hub, panel: quickLookPanel)
        camera = CameraDirector(scene: scene)
        services = AppServices(options: options)
        scene.onSelect = { [weak self] node in self?.handle(.click(node)) }
        scene.onReference = { [weak self] node in self?.inspector.reference(node) }
        scene.onMenu = { [weak self] node, event in self.map { NodeMenu.show(for: node, event: event, shell: $0) } }
    }

    // MARK: - Life

    /// Restores the World, starts the providers, shows the World, then follows its patches.
    func start() async throws {
        let feed = HubFeed(scene: scene, model: model, hub: core.hub)
        feed.onPatch = { [weak self] patch in self?.react(to: patch) }
        try await core.start()
        await feed.load()
        reconcile(from: UIMachine())
        services.start(model: model, hub: core.hub)
        let hub = core.hub
        let board = board
        let menuBoard = menuBoard
        let inspector = inspector
        tasks = [
            Task { await feed.follow() },
            Task { await inspector.run() },
            Task { await AskFeed(board: board, hub: hub, surface: Self.window).run() },
            Task { await AskFeed(board: menuBoard, hub: hub, surface: Self.menuBar).run() },
            Task { await self.answerNotices() },
            Task { await self.runScript() },
        ]
        followInspector()
        camera.fitSoon(inset: inspectorInset)
    }

    func stop() async {
        for task in tasks { task.cancel() }
        tasks = []
        await core.stop()
    }

    // MARK: - Events through the UI chart

    /// Steps chart 12 and makes everything follow it.
    func handle(_ event: UIEvent) {
        let before = model.ui
        model.handle(event)
        reconcile(from: before)
    }

    /// A key of the window. True when Halo used it.
    func press(_ key: String, typing: Bool) -> Bool {
        if typing, !UIKeys.isCommand(key) { return false }
        model.update(FocusMap.make(model.world, looks: model.looks, points: positions()))
        if !UIKeys.chartOwned.contains(key), inspector.handle(key, focused: scene.focused) {
            followInspectorNow()
            return true
        }
        let before = model.ui
        model.handle(.key(key))
        reconcile(from: before)
        return model.ui != before
    }

    private func positions() -> [NodeID: CGPoint] {
        Dictionary(uniqueKeysWithValues: model.world.nodes.keys.compactMap { id in scene.position(of: id).map { (id, $0) } })
    }

    func reconcile(from before: UIMachine) {
        let ui = model.ui
        showInspector(ui.inspected, changed: ui.inspected != before.inspected)
        if scene.focused != ui.focusedNode {
            scene.focused = ui.focusedNode
            Task { await quickLook.focusChanged(to: ui.focusedNode) }
        }
        if ui.overlay != before.overlay, ui.overlay == .quickLook || before.overlay == .quickLook {
            Task { await quickLook.toggle(ui.focusedNode) }
        }
        if inspector.composing != (ui.focus == .composer) { inspector.setComposing(ui.focus == .composer) }
        camera.follow(ui, from: before, inset: inspectorInset, newest: newestActive())
        let watched = NSApp.isActive ? ui.inspected : nil
        if let router = core.router { Task { await router.watch(watched) } }
    }

    private func showInspector(_ node: NodeID?, changed: Bool) {
        guard let node else {
            if inspector.isOpen { inspector.close() }
            if changed { camera.refit(inset: 0) }
            return
        }
        if inspector.current != node || !inspector.isOpen { inspector.open(node) }
        if changed { camera.center(on: node, inset: inspectorInset) }
    }

    var inspectorInset: CGFloat {
        model.ui.inspected == nil ? 0 : inspector.width + 2 * InspectorMetrics.margin
    }

    /// The newest session at work, which the camera follows after ⌘L.
    private func newestActive() -> NodeID? {
        model.facts.liveSessions.compactMap { model.world.nodes[$0] }.max { $0.since < $1.since }?.id
    }

    // MARK: - The inspector's own controls

    /// The panel's close button, back and forward, and the composer change the controller directly.
    /// Each change goes back into the chart as a panel or composer event.
    private func followInspector() {
        withObservationTracking {
            _ = (inspector.isOpen, inspector.current, inspector.composing)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followInspectorNow()
                self?.followInspector()
            }
        }
    }

    private func followInspectorNow() {
        let shown = inspector.isOpen ? inspector.current : nil
        if shown != model.ui.inspected { handle(.panel(shown)) }
        if inspector.composing != (model.ui.focus == .composer) { handle(.composer(inspector.composing)) }
    }

    // MARK: - The World

    private func react(to patch: WorldPatch) {
        services.react(to: patch, model: model, hub: core.hub)
        camera.react(to: patch, ui: model.ui, inset: inspectorInset, newest: newestActive())
    }

    /// A button pressed on a notification: Allow and Deny answer, a click shows the node.
    private func answerNotices() async {
        guard let answers = core.answers else { return }
        for await answer in answers.answers() {
            switch answer {
            case .send(let intent): _ = await core.hub.send(intent, from: Self.notification)
            case .show(let node): show(node)
            }
        }
    }

    /// A ⌘ drag out of the menu bar, or the Settings switch, writes `general.menuBarIcon`.
    func setMenuBarIcon(_ shown: Bool) {
        guard shown != model.flag(ShellSettings.menuBarIcon) else { return }
        send(.set(Setting(key: ShellSettings.menuBarIcon, value: .bool(shown))))
    }

    /// An intent from the window, such as a menu item.
    func send(_ intent: Intent) {
        let hub = core.hub
        Task { _ = await hub.send(intent, from: Self.window) }
    }

    /// Brings Halo to the front with the inspector on the node.
    func show(_ node: NodeID?) {
        openWindow()
        NSApp.activate()
        if let node { handle(.click(node)) }
    }

    // MARK: - Script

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
            try WindowSnapshot.write(shell: self, to: file)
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
