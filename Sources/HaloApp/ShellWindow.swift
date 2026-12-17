import AppKit
import HaloKit
import HaloUI
import SwiftUI

/// The window: the graph under a transparent, full-height title bar, the chrome over it,
/// and the inspector on the trailing edge.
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
            if shell.model.ui.isHistory { GraphView(scene: shell.history.scene, sky: sky) } else { GraphView(scene: shell.scene, sky: sky) }
            ShellChrome(shell: shell)
            if shell.model.ui.isHistory { HistoryChrome(history: shell.history) }
            HistoryInspector(history: shell.history)
            if shell.inspector.isOpen, !shell.history.isReplay {
                InspectorPanel(controller: shell.inspector) { node in PinnedCard(board: shell.board, node: node, shell: shell) }
                    .padding(InspectorMetrics.margin)
                    .transition(entrance.transition)
            }
        }
        .ignoresSafeArea()
        .animation(entrance.animation, value: shell.inspector.isOpen)
        .environment(\.keyMap, shell.settings.keyMap)
        .environment(\.haloTextSize, AppearanceSettings.textScale(shell.model.world.settings))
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

    private func attach(_ window: NSWindow) {
        shell.quickLookPanel.attach(to: window)
        keys.install(shell)
    }
}

/// The SwiftUI layer over the graph: node cards, the toolbar and the empty states.
/// While the onboarding is open, its sheet takes their place. The snapshot renders the same view over the offscreen scene.
struct ShellChrome: View {
    let shell: Shell

    var body: some View {
        ZStack {
            if shell.onboarding.step == nil {
                if !shell.history.isReplay {
                    TimelineView(.animation(paused: shell.board.requests.isEmpty)) { _ in
                        CardLayer(
                            board: shell.board, actions: shell.cardActions,
                            anchor: { GraphAnchors.anchor(of: $0, in: shell.shownScene) },
                            obstacles: { shell.shownScene.marksInView() }
                        )
                    }
                }
                EmptyStates(
                    facts: shell.model.facts, removed: SetupRows.removed(shell.model.world),
                    openSetup: { shell.onboarding.open(at: SetupEntry.connectStep) },
                    choose: { row, on in shell.send(.set(Setting(key: row.setting, value: .bool(on)))) }
                )
                Toolbar(model: shell.model, inspector: shell.inspectorInset) { name in shell.perform(named: name) }
                ShortcutOverlays(model: shell.model, actions: shell.overlayActions)
                NewSessionOverlay(model: shell.model, controller: shell.newSession) { shell.perform(.close) }
                ScanCapsule(guide: shell.onboarding)
            }
            OnboardingLayer(guide: shell.onboarding)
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
    var cardActions: AskActions {
        AskActions(board: board) { [weak self] node in self?.handle(.click(node)) }
    }

    var focusedCard: PermissionID? {
        guard case .card(let id) = model.ui.focus else { return nil }
        return id
    }
}
