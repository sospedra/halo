import AppKit
import HaloKit
import HaloUI
import SwiftUI

/// The window: the graph or History under a transparent, full-height title bar, the chrome over it,
/// and the inspector of that screen on the trailing edge.
struct ShellWindow: View {
    let shell: Shell
    let keys: WindowKeys
    @AppStorage(AppServices.inspectorWidthDefault) private var savedWidth = Double(InspectorMetrics.width)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow

    /// Appearance › Background and Grain. The settings store changes only when a setting does.
    private var sky: SkyLook { SkyLook(settings: shell.settings.values) }

    var body: some View {
        ZStack(alignment: .trailing) {
            screen
            ShellChrome(shell: shell)
            HistoryInspector(history: shell.history)
            if shell.inspector.isOpen, !shell.model.ui.isHistory {
                InspectorPanel(controller: shell.inspector) { node in PinnedCard(board: shell.board, node: node, shell: shell) }
                    .padding(InspectorMetrics.margin)
                    .transition(entrance.transition)
            }
            LaunchMarkLayer(since: shell.launched, sky: sky)
        }
        .ignoresSafeArea()
        .animation(entrance.animation, value: shell.inspector.isOpen)
        .environment(\.keyMap, shell.settings.keyMap)
        .environment(\.haloTextSize, AppearanceSettings.textScale(shell.model.tables.settings))
        .frame(minWidth: Metrics.minimumWindow.width, minHeight: Metrics.minimumWindow.height)
        .background(WindowReader { window in attach(window) })
        .onAppear {
            shell.inspector.resize(to: CGFloat(savedWidth))
            shell.openWindow = { openWindow(id: HaloMain.windowID) }
            shell.openSettings = {
                openWindow(id: HaloMain.settingsID)
                NSApp.activate()
            }
        }
        .onChange(of: shell.inspector.width) { _, width in savedWidth = Double(width) }
    }

    private var entrance: PanelEntrance { PanelEntrance.current(reduceMotion: reduceMotion) }

    /// The graph or History. A memory run of the probes' build can leave parts of it out: see `BenchStage`.
    @ViewBuilder private var screen: some View {
        #if HALO_BENCH
        BenchStage.screen(of: shell, sky: sky)
        #else
        ScreenStage(model: shell.model, scene: shell.scene, history: shell.history, sky: sky)
        #endif
    }

    private func attach(_ window: NSWindow) {
        #if HALO_BENCH
        BenchStage.place(window)
        #endif
        shell.window = window
        shell.quickLookPanel.attach(to: window)
        keys.install(shell)
    }
}

/// The SwiftUI layer over the screen: the toolbar and the overlays, and over the graph the node cards and the
/// empty states. While the onboarding is open, its sheet takes their place. The snapshot renders the same view.
struct ShellChrome: View {
    let shell: Shell
    /// A picture of the window draws the onboarding sheet on a flat surface: ImageRenderer draws no glass.
    var picture = false

    var body: some View {
        ZStack {
            if shell.onboarding.step == nil {
                if !shell.model.ui.isHistory {
                    TimelineView(.animation(paused: shell.board.requests.isEmpty)) { _ in
                        CardLayer(
                            board: shell.board, actions: shell.cardActions,
                            anchor: { GraphAnchors.anchor(of: $0, in: shell.scene) },
                            obstacles: { shell.scene.marksInView() }
                        )
                    }
                    EmptyStates(
                        facts: shell.model.facts, removed: SetupRows.removed(shell.model),
                        openSetup: { shell.onboarding.open(at: SetupEntry.connectStep) },
                        choose: { row, on in shell.send(.set(Setting(key: row.setting, value: .bool(on)))) }
                    )
                }
                HiddenBanners(rows: HiddenBanner.rows(shell.model.tables), above: shell.setupBanners) { shell.send($0) }
                SessionNotices(ends: shell.ends, above: shell.setupBanners + HiddenBanner.rows(shell.model.tables).count)
                Toolbar(model: shell.model, inspector: shell.inspectorInset) { name in shell.perform(named: name) }
                ShortcutOverlays(model: shell.model, actions: shell.overlayActions)
                NewSessionOverlay(model: shell.model, controller: shell.newSession) { shell.perform(.close) }
                ScanCapsule(guide: shell.onboarding)
                ResumeOverlay(offer: shell.resumeOffer)
            }
            OnboardingLayer(guide: shell.onboarding, drawing: picture ? .picture : .live)
        }
    }
}

/// A pending request or a question pins under the inspector header.
struct PinnedCard: View {
    let board: AskBoard
    let node: NodeID
    let shell: Shell

    var body: some View {
        if let row = board.request(of: node) {
            InspectorCard(row: row, actions: shell.cardActions)
        } else if let wait = board.wait(of: node) {
            WaitCard(row: wait, actions: shell.cardActions)
        }
    }
}

/// The onboarding step that connects Claude Code. The read-only banner opens it.
enum SetupEntry {
    static let connectStep = 2
}

/// Hands the hosting window to the app once the view is in it.
struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var found: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            found?(window)
        }
    }
}

extension Shell {
    /// The banners of the empty states. The banners of hidden sessions start under them.
    var setupBanners: Int {
        GraphChrome.banners(link: model.facts.link, removed: SetupRows.removed(model.tables).count)
    }

    var cardActions: AskActions {
        AskActions(board: board) { [weak self] node in self?.handle(.click(node)) }
    }

    var focusedCard: PermissionID? {
        guard case .card(let id) = model.ui.focus else { return nil }
        return id
    }
}
