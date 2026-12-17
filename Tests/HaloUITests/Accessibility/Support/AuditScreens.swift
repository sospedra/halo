import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The screens of Halo as a person meets them, each over a fixture World, ready for the audit.
/// A screen that another work package adds joins the list with one entry.
@MainActor enum AuditScreens {
    /// The screens this checkout builds: the window's screens, History, each onboarding step and each Settings pane.
    static let names = ["graph", "requests", "inspector", "menu bar", "empty sky", "read-only", "shortcuts", "search", "history", "old sessions"]
        + OnboardingFlow.steps.map { onboardingPrefix + "\($0)" }
        + SettingsPane.allCases.map { "settings " + $0.title }

    static let onboardingPrefix = "onboarding "

    static func audit(_ name: String) async throws -> ScreenAudit {
        switch name {
        case "graph": return try graph(name, fixture: "busy")
        case "requests": return try graph(name, fixture: "needs-you")
        case "inspector": return try inspector()
        case "menu bar": return try menuBar()
        case "empty sky": return try empty(name, link: nil)
        case "read-only": return try empty(name, link: "hookless")
        case "shortcuts": return try overlay(name, key: "⌘/")
        case "search": return try overlay(name, key: "⌘K")
        case "history": return try await history()
        case "old sessions": return try await oldSessions()
        case let step where step.hasPrefix(onboardingPrefix): return try await onboarding(Int(step.dropFirst(onboardingPrefix.count)) ?? 1)
        default: return try settings(name)
        }
    }

    /// Nodes scale in for 350 ms. The audit reads the graph after that.
    static let settled = 1.0

    /// A settled scene of a fixture at its fit, with the sky behind it read once before a window shows it.
    struct Stage {
        let world: World
        let scene: GraphScene
        let sky: CGImage
        let texts: [GraphText]
        let board: AskBoard
        let model: ShellModel

        /// The window's backdrop, without the graph's own texts.
        @MainActor var backdrop: Backdrop { Backdrop(size: Scenes.board, sky: sky) }
    }

    static func stage(_ fixture: String) throws -> Stage {
        try stage(world: Scenes.world(fixture))
    }

    static func stage(world: World) throws -> Stage {
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: settled)
        let texts = scene.texts()
        scene.showsSkyOnly(true)
        headless.frame(at: settled + 0.1)
        let sky = try XCTUnwrap(headless.snapshot())
        scene.showsSkyOnly(false)
        let model = ShellModel(looks: ShellLooks())
        model.show(world)
        return Stage(world: world, scene: scene, sky: sky, texts: texts, board: AskBoard(looks: ShellLooks(), world: world), model: model)
    }

    /// The window: the graph, its node cards and the toolbar, as the shell composes them.
    static func graph(_ name: String, fixture: String) throws -> ScreenAudit {
        let stage = try stage(fixture)
        let audit = ScreenAudit(name, backdrop: Backdrop(size: Scenes.board, sky: stage.sky, texts: stage.texts), content: window(stage))
        audit.settle(until: cards(stage.board.requests.count))
        return audit
    }

    /// The screen shows one Allow button per pending request, on its node card.
    static func cards(_ count: Int) -> ([AXItem]) -> Bool {
        { items in items.filter { $0.role == "AXButton" && $0.name.hasPrefix("Allow") }.count >= count }
    }

    static func window(_ stage: Stage) -> some View {
        ZStack {
            GraphView(scene: stage.scene)
            CardLayer(board: stage.board, actions: AskActions(board: stage.board) { _ in }) { GraphAnchors.anchor(of: $0, in: stage.scene) }
            Toolbar(model: stage.model) { _ in }
        }
    }

    /// The inspector on a session that asks, with its pinned request card.
    static func inspector() throws -> ScreenAudit {
        let stage = try stage("needs-you")
        let controller = InspectorController(hub: FixedHub(fixed: stage.world), world: stage.world)
        let asking = try XCTUnwrap(stage.board.requests.first?.node)
        controller.open(asking)
        let panel = InspectorPanel(controller: controller) { node in
            if let row = stage.board.request(of: node) { InspectorCard(row: row, actions: AskActions(board: stage.board) { _ in }) }
        }
        let content = ZStack(alignment: .trailing) {
            window(stage)
            panel.padding(InspectorMetrics.margin)
        }
        let audit = ScreenAudit("inspector", backdrop: stage.backdrop, content: content)
        audit.settle(until: cards(stage.board.requests.count + 1))
        return audit
    }

    /// The menu bar popover over the sky.
    static func menuBar() throws -> ScreenAudit {
        let stage = try stage("needs-you")
        let actions = AskActions(board: stage.board) { _ in }
        let content = MenuBarContent(
            model: stage.model, requests: MenuBarRequests(board: stage.board, actions: actions),
            open: { _ in }, settings: {}, quit: {}
        )
        return ScreenAudit("menu bar", backdrop: stage.backdrop, content: ZStack(alignment: .topTrailing) {
            SkyView()
            content.haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius))
        })
    }

    /// The sky with no session, or with hooks off, and its one line.
    static func empty(_ name: String, link: String?) throws -> ScreenAudit {
        let stage = try stage("empty")
        var world = stage.world
        world.core = "live"
        if let link { world.providers = [ProviderID("claude-code"): link] }
        let facts = WorldFacts(world, looks: ShellLooks())
        return ScreenAudit(name, backdrop: stage.backdrop, content: ZStack {
            GraphView(scene: stage.scene)
            EmptyStates(facts: facts) {}
            Toolbar(model: stage.model) { _ in }
        })
    }

    /// An overlay of chart 12 over the window, opened by its key.
    static func overlay(_ name: String, key: String) throws -> ScreenAudit {
        let stage = try stage("busy")
        stage.model.handle(.key(key))
        return ScreenAudit(name, backdrop: stage.backdrop, content: ZStack {
            window(stage)
            ShortcutOverlays(model: stage.model, actions: OverlayActions())
        })
    }

    /// History at 14:32 of the busy day: the replayed graph, the toolbar, the caption, the event list and the timeline.
    /// The replayed graph fits the small space over the timeline, below zoom 1, where names keep their size on screen,
    /// so the audit reads the graph's own texts too.
    static func history() async throws -> ScreenAudit {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        await window.open()
        window.history.scrub(to: HistoryWindow.at("14:32:00"))
        await window.history.settle()
        let scene = window.history.scene
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        window.history.fit(animated: false)
        headless.frame(at: settled)
        let texts = scene.texts()
        scene.showsSkyOnly(true)
        headless.frame(at: settled + 0.1)
        let sky = try XCTUnwrap(headless.snapshot())
        scene.showsSkyOnly(false)
        let content = ZStack {
            GraphView(scene: scene)
            Toolbar(model: window.model) { _ in }
            HistoryChrome(history: window.history)
        }
        return ScreenAudit("history", backdrop: Backdrop(size: HistoryWindow.size, sky: sky, texts: texts), content: content)
    }

    /// History at now, with three old sessions: the toolbar, the caption, the old sessions, the event list and
    /// the timeline over the sky. No graph draws.
    static func oldSessions() async throws -> ScreenAudit {
        let window = HistoryWindow(hub: try HistoryPicture.eveningHub())
        await window.open()
        let sky = try XCTUnwrap(Headless.render(SkyView(), HistoryWindow.size))
        let content = ZStack {
            Toolbar(model: window.model) { _ in }
            HistoryChrome(history: window.history)
        }
        return ScreenAudit("old sessions", backdrop: Backdrop(size: HistoryWindow.size, sky: sky), content: content)
    }

    /// One step of the onboarding sheet over the sky it fills, as the onboarding render test stages it.
    static func onboarding(_ step: Int) async throws -> ScreenAudit {
        let busy = try Scenes.world("busy")
        let world = try OnboardingRenderTests.sky(step, busy)
        let rig = GuideRig(OnboardingRenderTests.sheetWorld(step, world))
        rig.listed = step == OnboardingFlow.connect ? OnboardingWorlds.listed : [:]
        if step == OnboardingFlow.last { OnboardingRenderTests.noteReadOnly(rig, busy) }
        rig.guide.open(at: step)
        await rig.guide.refreshSteps()
        let stage = try stage(world: world)
        return ScreenAudit(onboardingPrefix + "\(step)", backdrop: stage.backdrop, content: ZStack {
            GraphView(scene: stage.scene)
            OnboardingLayer(guide: rig.guide)
        })
    }

    /// One pane of the Settings window, a standard window on the system's dark window background.
    static func settings(_ name: String) throws -> ScreenAudit {
        let world = try Scenes.world("busy")
        let store = SettingsStore()
        store.show(world)
        store.pane = try XCTUnwrap(SettingsPane.allCases.first { "settings " + $0.title == name })
        let size = CGSize(width: 900, height: 640)
        let background = Color(nsColor: .windowBackgroundColor).environment(\.colorScheme, .dark)
        let sky = try XCTUnwrap(DisplayTests.render(background, size: size))
        return ScreenAudit(name, backdrop: Backdrop(size: size, sky: sky), content: SettingsView(store: store))
    }
}
