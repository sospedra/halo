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
    let settings = SettingsStore()
    let router: KeyRouter
    let requestPanel: RequestPanel
    var globalKeys: GlobalKeys?
    let history: HistoryController
    let screens: ScreenSwitch
    let costDay: CostDay
    let newSession: NewSessionController
    let resumeOffer = ResumeOffer()
    let ends: SessionEnds
    /// Opens the window from outside a view, such as a notification or the menu bar. The views set it.
    var openWindow: () -> Void = {}
    /// Opens the Settings window. The views set it.
    var openSettings: () -> Void = {}
    /// The window of the graph and History. The views set it. No view hosts the live graph while History shows,
    /// so the keys find the window here.
    weak var window: NSWindow?
    private(set) lazy var onboarding = makeOnboarding()
    private(set) lazy var feed = HubFeed(scene: scene, model: model, hub: core.hub)
    private let launchedAt = ContinuousClock.now
    /// The moment of the launch, for the launch mark.
    let launched = Date()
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
        let ends = SessionEnds(hub: core.hub, surface: Self.window)
        self.ends = ends
        camera = CameraDirector(scene: scene) { [model] in
            GraphChrome.banners(link: model.facts.link, removed: SetupRows.removed(model).count)
                + HiddenBanner.rows(model.tables).count + ends.notices.count
        }
        services = AppServices(options: options, config: core.place.config)
        settings.commandLink = HelperCommand.offer(options)
        settings.configured = core.hookPort.map { [ShellSettings.port: .number(Double($0))] } ?? [:]
        router = KeyRouter(model: model, inspector: inspector, board: board)
        requestPanel = RequestPanel(board: menuBoard)
        history = HistoryController(hub: core.hub, model: model, options: .app(options, model: model))
        screens = ScreenSwitch(scene: scene)
        costDay = CostDay(hub: core.hub, follows: options.replay == nil)
        newSession = NewSessionController(hub: core.hub)
        history.chart = { [weak self] event in self?.handle(event) }
        scene.onSelect = { [weak self] node in self?.handle(.click(node)) }
        scene.onReference = { [weak self] node in self?.inspector.reference(node) }
        scene.onMenu = { [weak self] node, event in self.map { NodeMenu.show(for: node, event: event, shell: $0) } }
        scene.accessibility.decide = { [weak board] id, decision in board?.decide(id, decision) }
        resumeOffer.send = { [weak self] intent in self?.send(intent) }
        ends.onNotice = { [weak self] in self?.openWindow() }
        wireKeys()
    }

    // MARK: - Life

    /// Restores the World, starts the providers, shows the World, then follows its patches.
    func start() async throws {
        let feed = feed
        feed.onPatch = { [weak self] patch in self?.react(to: patch) }
        try await core.start()
        await feed.load()
        settings.show(model.world)
        costDay.follow(scene)
        globalKeys?.start(settings.keyMap)
        followKeys()
        reconcile(from: UIMachine())
        openOnboarding()
        applySettingsAtLaunch()
        openHistoryIfAsked()
        offerResume()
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
            Task { await self.hearStarts() },
            Task { await self.hearEnds() },
            Task { await self.runScript() },
        ]
        followInspector()
        camera.fitSoon(inset: inspectorInset)
    }

    func stop() async {
        globalKeys?.stop()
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

    /// A key of the window, through the KeyMap.
    func press(_ chord: KeyChord, typing: Bool) -> KeyOutcome {
        if typing, !chord.isCommand { return .unused }
        model.update(focusMap())
        let before = model.ui
        let outcome = router.press(chord, typing: typing)
        follow(outcome, from: before)
        return outcome
    }

    /// A command from a menu item or a toolbar button, as its key would run it.
    func perform(_ command: KeyCommand) {
        model.update(focusMap())
        let before = model.ui
        follow(router.run(command), from: before)
    }

    /// A toolbar button names its command by its key in the default table.
    func perform(named name: String) {
        if let control = ZoomControl.named(name) { return zoom(control) }
        guard let command = KeyCommand.named(name, in: router.view) else { return }
        perform(command)
    }

    /// A zoom button with no key of its own, such as Actual size: the camera leaves fit, as after a move by hand.
    private func zoom(_ control: ZoomControl) {
        handle(.camera)
        control.perform(on: scene)
    }

    /// Brings the window in line with what a command did.
    private func follow(_ outcome: KeyOutcome, from before: UIMachine) {
        switch outcome {
        case .chart: reconcile(from: before)
        case .inspector: followInspectorNow()
        case .unused, .done, .text: break
        }
    }

    /// Focus visits only the nodes on the graph. The Sessions settings keep some off it.
    private func focusMap() -> FocusMap {
        var shown = model.world
        shown.nodes = shown.nodes.filter { scene.drawing(of: $0.key)?.isGone == false }
        return FocusMap.make(shown, looks: model.looks, points: positions())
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
        screens.follow(ui)
        history.follow(ui, from: before)
        newSession.follow(ui, from: before, in: model.world)
        let watched = NSApp.isActive && !ui.isHistory ? ui.inspected : nil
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

    func followInspectorNow() {
        let shown = inspector.isOpen ? inspector.current : nil
        if shown != model.ui.inspected { handle(.panel(shown)) }
        if inspector.composing != (model.ui.focus == .composer) { handle(.composer(inspector.composing)) }
    }

    // MARK: - The World

    private func react(to patch: WorldPatch) {
        settings.apply(patch, to: model.world)
        services.react(to: patch, model: model, hub: core.hub)
        applySettings(patch)
        history.react(to: patch)
        onboarding.observe(patch)
        camera.react(to: patch, ui: model.ui, inset: inspectorInset, newest: newestActive())
        costDay.follow(scene)
        if patch.core != nil { offerResume() }
    }

    /// The launch sheet decides once, when the first scan ended.
    private func offerResume() {
        guard !resumeOffer.decided else { return }
        resumeOffer.observe(model.world, isLive: model.facts.isLive)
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

    /// The new session sheet hears each provider's answer to a start.
    private func hearStarts() async {
        for await answer in core.startAnswers { newSession.answer(answer) }
    }

    /// An end command whose processes did not all stop shows as a notice in the window.
    private func hearEnds() async {
        for await marks in core.endFailures { ends.stillRuns(marks, in: model.world) }
    }

    /// A ⌘ drag out of the menu bar, or the Settings switch, writes `general.menuBarIcon`.
    func setMenuBarIcon(_ shown: Bool) {
        guard shown != model.flag(ShellSettings.menuBarIcon) else { return }
        send(.set(Setting(key: ShellSettings.menuBarIcon, value: .bool(shown))))
    }

    /// An intent from the window, such as a menu item. A setting shows at once: see `HubFeed.send`.
    func send(_ intent: Intent) {
        feed.send(intent, from: Self.window)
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

    /// True for a quit nobody can answer, so the quit dialog stays closed.
    static var quitsUnasked = false

    /// A quit with nobody to ask: launchd's SIGTERM, a script, a start that failed.
    /// AppKit quits from the run loop. Inside a main-actor job, the drain that follows `terminateLater`
    /// could never run, because the main queue does not reenter.
    static func quit() {
        quitsUnasked = true
        quitFromPerson()
    }

    /// A quit the person asked for outside the app menu. It asks as ⌘Q does.
    static func quitFromPerson() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    /// Tells the core what the quit dialog answered, then stops.
    func quit(with answer: QuitAnswer) async {
        for intent in answer.intents { _ = await core.hub.send(intent, from: Self.window) }
        await stop()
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
