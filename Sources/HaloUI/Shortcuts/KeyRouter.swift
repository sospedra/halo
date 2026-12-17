import AppKit
import HaloKit

/// What the router asks of the app: the things outside the window's views. The app sets each one.
public struct KeyActions {
    /// Puts text on the pasteboard (K15).
    public var copy: @MainActor (String) -> Void = KeyActions.pasteboard
    /// Opens Settings (K23).
    public var settings: @MainActor () -> Void = {}
    /// History's own keys: step, marks and speed, and in History ⌘0 and esc. True when History used the key.
    public var history: @MainActor (KeyCommand) -> Bool = { _ in false }
    /// Zooms the graph by a factor around the middle of the window (K7).
    public var zoom: @MainActor (CGFloat) -> Void = { _ in }
    /// A key of any app, run from its menu item (K28, K29).
    public var anyApp: @MainActor (KeyCommand) -> Void = { _ in }

    public init() {}

    @MainActor public static func pasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// What a press did, so the window knows what to bring in line with chart 12.
public enum KeyOutcome: Sendable, Equatable {
    case unused         // no command, or the command changed nothing
    case chart          // chart 12 moved: the window reconciles
    case inspector      // the inspector moved: chart 12 follows it
    case done           // an intent went out, or the app acted
    case text           // the focused text field takes the key: the app hands it there, past the menus
}

/// The window's one key router. A press becomes a command through the KeyMap, and the command reaches
/// the part of the window it drives by its name in the default table. Menu items run the same commands.
@MainActor public final class KeyRouter {
    public let model: ShellModel
    public let inspector: InspectorController
    public let board: AskBoard
    public var actions: KeyActions
    /// The current keys. Settings changes them.
    public var keyMap: @MainActor () -> KeyMap

    public init(model: ShellModel, inspector: InspectorController, board: AskBoard) {
        self.model = model
        self.inspector = inspector
        self.board = board
        actions = KeyActions()
        keyMap = { .standard }
    }

    /// The view a press lands in.
    public var view: KeyView { model.ui.isHistory ? .history : .graph }

    /// A key of the window. A text field takes plain keys first, and K9 to K11 too (TextFieldKeys).
    @discardableResult
    public func press(_ chord: KeyChord, typing: Bool = false) -> KeyOutcome {
        if typing, !chord.isCommand { return .unused }
        guard let command = keyMap().command(for: chord, in: view) else { return .unused }
        if typing, TextFieldKeys.takes(command, composing: model.ui.focus == .composer) { return .text }
        return run(command)
    }

    /// A command, from a key, a menu item or a toolbar button. While a sheet covers the requests, K9 to K11
    /// answer none behind it: ⌘⌫ and ⌘↩ go to the sheet.
    @discardableResult
    public func run(_ command: KeyCommand) -> KeyOutcome {
        switch command.spec.target {
        case .permission:
            guard !sheetCoversRequests else { return .unused }
            return board.press(command.name, on: focus) ? .done : .unused
        case .copy: return copy()
        case .settings:
            actions.settings()
            return .done
        case .anyApp:
            actions.anyApp(command)
            return .done
        case .inspector: return drivesInspector(command) ? .inspector : step(command)
        case .chart: return step(command)
        }
    }

    /// The inspector of the graph takes its keys only while the graph shows.
    private func drivesInspector(_ command: KeyCommand) -> Bool {
        view == .graph && inspector.handle(command.name, focused: model.ui.focusedNode)
    }

    /// The new session sheet takes the keys in its text fields. The onboarding hides the cards,
    /// and its Keys step answers a sample request with them.
    private var sheetCoversRequests: Bool {
        switch model.ui.overlay {
        case .newSession, .onboarding: true
        default: false
        }
    }

    /// What K9 to K11 act on: the focused card, else the focused node.
    public var focus: KeyFocus {
        guard case .card(let id) = model.ui.focus else { return KeyFocus(node: model.ui.focusedNode) }
        return KeyFocus(card: id, node: model.ui.focusedNode)
    }

    private func step(_ command: KeyCommand) -> KeyOutcome {
        let overlay = model.ui.overlay
        let moved = model.handle(.key(command.name))
        if let factor = Self.zoom(command) { actions.zoom(factor) }
        let used = reachesHistory(command, under: overlay) && actions.history(command)
        if moved { return .chart }
        return used ? .done : .unused
    }

    /// History takes its own keys. While it shows, it also takes ⌘0, and esc when no overlay was open to close.
    private func reachesHistory(_ command: KeyCommand, under overlay: UIOverlay) -> Bool {
        if command.spec.scope == .history { return true }
        guard view == .history else { return false }
        return command == .fit || (command == .close && overlay == .none)
    }

    private func copy() -> KeyOutcome {
        guard let id = model.ui.focusedNode, let node = model.world.nodes[id] else { return .unused }
        actions.copy(CopyText.of(node))
        return .done
    }

    static func zoom(_ command: KeyCommand) -> CGFloat? {
        switch command {
        case .zoomIn: ShortcutMetrics.zoomStep
        case .zoomOut: 1 / ShortcutMetrics.zoomStep
        default: nil
        }
    }
}

/// What K15 copies: the name, or the path of an artifact or a process.
public enum CopyText {
    public static func of(_ node: Node) -> String {
        switch node.kind {
        case .artifact: node.facts.path ?? node.name
        case .process: node.facts.path ?? node.facts.folder ?? node.name
        default: node.name
        }
    }
}
