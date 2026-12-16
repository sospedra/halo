import AppKit
import HaloKit
import SwiftUI

/// K29: the newest pending request in a small glass panel over any app, ready for K9 to K11.
/// The panel closes on esc, on an answer, or when the request ends elsewhere.
@MainActor @Observable public final class RequestPanel {
    public let board: AskBoard
    /// The request the panel shows.
    public private(set) var shown: PermissionID?
    @ObservationIgnored public var keyMap: @MainActor () -> KeyMap = { .standard }
    @ObservationIgnored public var inspect: @MainActor (NodeID) -> Void = { _ in }
    @ObservationIgnored private let windowed: Bool
    @ObservationIgnored private var window: RequestWindow?

    /// `windowed` false keeps the panel off screen, for tests.
    public init(board: AskBoard, windowed: Bool = true) {
        self.board = board
        self.windowed = windowed
    }

    /// The pending request that arrived last.
    public static func newest(in board: AskBoard) -> AskRow? {
        board.requests.max { $0.since < $1.since }
    }

    /// The row the panel shows, while it still pends.
    public var row: AskRow? {
        shown.flatMap { id in board.requests.first { $0.id == id } }
    }

    /// K29. With no pending request, nothing opens.
    public func showNewest() {
        guard let newest = Self.newest(in: board) else { return close() }
        shown = newest.id
        guard windowed else { return }
        let window = window ?? makeWindow()
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// A key of the panel. K9 to K11 answer the shown request. Esc closes. True when the panel used the key.
    @discardableResult
    public func press(_ chord: KeyChord) -> Bool {
        guard let id = shown, let command = keyMap().command(for: chord, in: .graph) else { return false }
        switch command.spec.target {
        case .permission:
            let sent = board.press(command.name, on: KeyFocus(card: id))
            if sent { close() }
            return sent
        default:
            guard command == .close else { return false }
            close()
            return true
        }
    }

    public func close() {
        shown = nil
        window?.orderOut(nil)
    }

    private func makeWindow() -> RequestWindow {
        let window = RequestWindow()
        window.onKey = { [weak self] event in KeyChord(event: event).map { self?.press($0) ?? false } ?? false }
        window.onCancel = { [weak self] in self?.close() }
        let host = NSHostingController(rootView: RequestPanelView(panel: self))
        host.sizingOptions = .preferredContentSize
        window.contentViewController = host
        return window
    }
}

/// The card of the shown request, as the inspector draws it. An answered request closes the panel.
struct RequestPanelView: View {
    let panel: RequestPanel

    var body: some View {
        Group {
            if let row = panel.row {
                InspectorCard(row: row, actions: AskActions(board: panel.board) { node in
                    panel.close()
                    panel.inspect(node)
                })
            }
        }
        .frame(width: ShortcutMetrics.panelWidth)
        .environment(\.keyMap, panel.keyMap())
        .environment(\.haloTextSize, AppearanceSettings.textScale(panel.board.world.settings))
        .environment(\.colorScheme, .dark)
        .onChange(of: panel.row == nil) { _, gone in if gone { panel.close() } }
    }
}

/// A floating panel that takes keys without bringing Halo to the front.
final class RequestWindow: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onCancel: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: true)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKey(event) || super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }
}
