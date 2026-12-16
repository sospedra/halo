import HaloKit
import SwiftUI

/// One key of a permission request. The key sends what the person pressed. Chart 2 decides the rest,
/// so ⌘↩ on a risky request only publishes a hint.
public struct PermissionKey: Identifiable, Sendable, Equatable {
    public let command: KeyCommand
    public let id: String             // the spec's key ID, such as "K9"
    public let keys: String           // the command's name in the KeyMap, its default key, such as "⌘↩"
    public let title: String
    public let decision: Decision
    public let key: KeyEquivalent     // the default key, without its modifiers
    public let modifiers: EventModifiers

    init(_ command: KeyCommand, _ decision: Decision) {
        let chord = command.defaultChord
        self.command = command
        id = command.spec.row
        keys = command.name
        title = command.title
        self.decision = decision
        key = chord.shortcut?.key ?? .return
        modifiers = chord.eventModifiers
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.command == rhs.command }
}

/// K9, K10 and K11, read from the one KeyMap.
public enum PermissionKeys {
    public static let allow = PermissionKey(.allow, .allow(confirmed: false))
    public static let allowAlways = PermissionKey(.allowAlways, .allowAlways)
    public static let deny = PermissionKey(.deny, .deny(message: nil, stop: false))

    public static let table = [allow, allowAlways, deny]

    /// The row of a key equivalent, such as "⌘↩".
    public static func row(_ keys: String) -> PermissionKey? {
        table.first { $0.keys == keys }
    }

    /// The intent of a key: its decision on the request of the focused card, else on the focused node's request.
    /// Nil when the key is not a permission key or nothing focused has a pending request.
    public static func intent(_ keys: String, on focus: KeyFocus, in rows: [AskRow]) -> Intent? {
        guard let row = row(keys), let target = target(focus, in: rows) else { return nil }
        return .decide(target, row.decision)
    }

    static func target(_ focus: KeyFocus, in rows: [AskRow]) -> PermissionID? {
        if let card = focus.card, rows.contains(where: { $0.id == card }) { return card }
        return rows.last { $0.node == focus.node }?.id
    }
}

/// What a key acts on: the focused card, such as the inspector card, and the focused node.
public struct KeyFocus: Sendable, Equatable {
    public var card: PermissionID?
    public var node: NodeID?

    public init(card: PermissionID? = nil, node: NodeID? = nil) {
        self.card = card
        self.node = node
    }
}

/// What a click on a card button sends. A click is a deliberate act: Allow is confirmed.
public enum PermissionClicks {
    public static let allow = Decision.allow(confirmed: true)
    public static let allowAlways = Decision.allowAlways
    public static let deny = Decision.deny(message: nil, stop: false)
    public static let pass = Decision.pass

    public static func deny(message: String, stop: Bool) -> Decision {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return .deny(message: text.isEmpty ? nil : text, stop: stop)
    }
}

extension View {
    /// Answers the focused request with K9, K10 and K11 from anywhere in the window, also from the composer.
    /// `focus` names the focused card and the focused node at the moment of the key.
    public func permissionKeys(_ board: AskBoard, focus: @escaping @MainActor () -> KeyFocus) -> some View {
        background(PermissionKeyButtons(board: board, focus: focus))
    }
}

/// Hidden buttons that carry the three keys, as the person set them.
struct PermissionKeyButtons: View {
    let board: AskBoard
    let focus: @MainActor () -> KeyFocus
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        ZStack {
            ForEach(PermissionKeys.table) { row in
                Button(row.title) { press(row) }
                    .keyboardShortcut(keyMap.chord(row.command).shortcut)
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func press(_ row: PermissionKey) {
        board.press(row.keys, on: focus())
    }
}
