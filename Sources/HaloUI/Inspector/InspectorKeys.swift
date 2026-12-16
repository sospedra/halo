import Foundation
import HaloKit

/// What a key does to the inspector.
public enum InspectorKeyAction: Sendable, Hashable {
    case reply(NodeID)          // K12: open the inspector on the session with the composer focused
    case reference(NodeID)      // K13: put a reference to the node in the composer
    case focusTerminal(NodeID)  // K14: decision 9.3, interrupt focuses the terminal
    case open(NodeID)           // K17: open the node in the inspector
    case toggle(NodeID?)        // K18: show or hide the inspector
}

/// What the window knows when a key comes: the focused node, and where the keyboard is.
public struct InspectorKeyContext: Sendable, Hashable {
    public var focused: NodeID?
    public var focusedKind: NodeKind?
    public var focusedOwner: NodeID?
    public var isOpen: Bool
    public var composing: Bool

    public init(focused: NodeID?, focusedKind: NodeKind?, focusedOwner: NodeID? = nil, isOpen: Bool, composing: Bool) {
        self.focused = focused
        self.focusedKind = focusedKind
        self.focusedOwner = focusedOwner
        self.isOpen = isOpen
        self.composing = composing
    }
}

/// K12, K13, K14, K17 and K18. The keys are the defaults of the Keyboard table. A text field takes plain keys
/// first, so @ and ↩ type as usual in the composer.
public enum InspectorKeys {
    public static let reply = "⌘R"
    public static let reference = "@"
    public static let interrupt = "⌘."
    public static let open = "↩"
    public static let toggle = "⌘I"

    public static func action(for key: String, _ context: InspectorKeyContext) -> InspectorKeyAction? {
        if key == toggle { return .toggle(context.focused) }
        guard !context.composing, let node = context.focused, let kind = context.focusedKind else { return nil }
        switch key {
        case reply: return chats(kind) ? .reply(node) : nil
        case reference: return context.isOpen ? .reference(node) : nil
        case interrupt: return isAgent(kind) ? .focusTerminal(kind == .subagent ? context.focusedOwner ?? node : node) : nil
        case open: return .open(node)
        default: return nil
        }
    }

    static func chats(_ kind: NodeKind) -> Bool { kind == .session || kind == .teammate }
    static func isAgent(_ kind: NodeKind) -> Bool { chats(kind) || kind == .subagent }
}
