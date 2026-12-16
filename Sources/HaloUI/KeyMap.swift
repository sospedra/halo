import AppKit
import HaloKit
import SwiftUI

// MARK: - Commands

/// Where a key acts. A window key acts in Graph and in History. A key of any app goes through KeyboardShortcuts.
public enum KeyScope: Sendable, Hashable {
    case window, graph, history, anyApp

    /// Two keys clash when they share a chord and a place where both act.
    func overlaps(_ other: KeyScope) -> Bool {
        self == other || self == .window || other == .window || self == .anyApp || other == .anyApp
    }

    func acts(in view: KeyView) -> Bool {
        switch self {
        case .window: true
        case .graph: view == .graph
        case .history: view == .history
        case .anyApp: false
        }
    }
}

/// The view of the window that a key press lands in.
public enum KeyView: Sendable, Hashable { case graph, history }

/// Which part of the window a command drives.
public enum KeyTarget: Sendable, Hashable {
    case chart          // chart 12, by the command's name
    case inspector      // the inspector first, then chart 12
    case permission     // the focused request
    case copy, settings
    case anyApp         // KeyboardShortcuts calls it, from any app
}

/// The groups of the shortcuts sheet, in the order of the Shortcuts board.
public enum KeyGroup: String, CaseIterable, Sendable, Hashable {
    case navigate, act, view, history, anyApp

    public var title: String {
        switch self {
        case .navigate: "Navigate"
        case .act: "Act on the focused node"
        case .view: "View"
        case .history: "History"
        case .anyApp: "From any app"
        }
    }
}

/// What one command of the Keyboard table is: its row, its title, its default chord, where it acts and what it drives.
public struct KeySpec: Sendable, Hashable {
    public let row: String
    public let title: String
    public let chord: String
    public let scope: KeyScope
    public let target: KeyTarget

    init(_ row: String, _ title: String, _ chord: String) {
        (self.row, self.title, self.chord, scope, target) = (row, title, chord, .window, .chart)
    }

    private init(_ spec: KeySpec, scope: KeyScope, target: KeyTarget) {
        (row, title, chord, self.scope, self.target) = (spec.row, spec.title, spec.chord, scope, target)
    }

    /// The same command, acting only where the scope says.
    func acting(in scope: KeyScope) -> KeySpec { KeySpec(self, scope: scope, target: target) }

    /// The same command, driving another part of the window.
    func driving(_ target: KeyTarget) -> KeySpec { KeySpec(self, scope: scope, target: target) }
}

/// Every action that has a key. A row of the Keyboard table with two or four keys holds one command per key.
public enum KeyCommand: String, CaseIterable, Sendable, Hashable, Identifiable {
    case search, needsYou, left, right, up, down, next, previous, filter, fit, zoomIn, zoomOut, live
    case allow, allowAlways, deny, reply, reference, interrupt, copy
    case quickLook, open, inspector, close, graph, history, shortcuts, settings
    case play, stepBack, stepForward, previousMark, nextMark, slower, faster
    case showHalo, newestRequest
    case newSession

    public var id: String { rawValue }

    public var spec: KeySpec {
        switch self {
        case .search: KeySpec("K1", "Search and commands", "⌘K")
        case .needsYou: KeySpec("K2", "Next session that needs you", "⌘J")
        case .left: KeySpec("K3", "Move left", "←").acting(in: .graph)
        case .right: KeySpec("K3", "Move right", "→").acting(in: .graph)
        case .up: KeySpec("K3", "Move up", "↑").acting(in: .graph)
        case .down: KeySpec("K3", "Move down", "↓").acting(in: .graph)
        case .next: KeySpec("K4", "Next by priority", "⇥").acting(in: .graph)
        case .previous: KeySpec("K4", "Previous by priority", "⇧⇥").acting(in: .graph)
        case .filter: KeySpec("K5", "Filter by project", "⌘F")
        case .fit: KeySpec("K6", "Fit everything", "⌘0")
        case .zoomIn: KeySpec("K7", "Zoom in", "⌘+")
        case .zoomOut: KeySpec("K7", "Zoom out", "⌘−")
        case .live: KeySpec("K8", "Follow live", "⌘L")
        case .allow: KeySpec("K9", "Allow", "⌘↩").driving(.permission)
        case .allowAlways: KeySpec("K10", "Always allow", "⌥⌘↩").driving(.permission)
        case .deny: KeySpec("K11", "Deny", "⌘⌫").driving(.permission)
        case .reply: KeySpec("K12", "Reply in chat", "⌘R").driving(.inspector)
        case .reference: KeySpec("K13", "Reference the focused node", "@").acting(in: .graph).driving(.inspector)
        case .interrupt: KeySpec("K14", "Interrupt the session", "⌘.").driving(.inspector)
        case .copy: KeySpec("K15", "Copy name or path", "⇧⌘C").driving(.copy)
        default: viewSpec
        }
    }

    private var viewSpec: KeySpec {
        switch self {
        case .quickLook: KeySpec("K16", "Quick Look", "Space").acting(in: .graph)
        case .open: KeySpec("K17", "Open in inspector", "↩").acting(in: .graph)
        case .inspector: KeySpec("K18", "Show or hide inspector", "⌘I")
        case .close: KeySpec("K19", "Close", "esc")
        case .graph: KeySpec("K20", "Graph", "⌘1")
        case .history: KeySpec("K21", "History", "⌘2")
        case .shortcuts: KeySpec("K22", "Keyboard shortcuts", "⌘/")
        case .settings: KeySpec("K23", "Settings…", "⌘,").driving(.settings)
        default: historySpec
        }
    }

    private var historySpec: KeySpec {
        switch self {
        case .play: KeySpec("K24", "Play or pause", "Space").acting(in: .history)
        case .stepBack: KeySpec("K25", "Step back one event", "←").acting(in: .history)
        case .stepForward: KeySpec("K25", "Step forward one event", "→").acting(in: .history)
        case .previousMark: KeySpec("K26", "Previous wait or error", "⇧←").acting(in: .history)
        case .nextMark: KeySpec("K26", "Next wait or error", "⇧→").acting(in: .history)
        case .slower: KeySpec("K27", "Slower", "[").acting(in: .history)
        case .faster: KeySpec("K27", "Faster", "]").acting(in: .history)
        case .showHalo: KeySpec("K28", "Show Halo", "⌥⌘H").acting(in: .anyApp).driving(.anyApp)
        case .newestRequest: KeySpec("K29", "Answer the newest request", "⌥⌘J").acting(in: .anyApp).driving(.anyApp)
        default: KeySpec("K30", "New session…", "⌘N")
        }
    }

    public var title: String { spec.title }

    /// The command's key in the default table. Chart 12, the inspector and the permission board know a command
    /// by this name, so a remapped key reaches them as the key it replaces.
    public var name: String { spec.chord }

    public var defaultChord: KeyChord { KeyChord(spec.chord) ?? KeyChord(spec.chord, []) }

    /// The setting that holds the command's key, such as "shortcuts.allow".
    public var settingKey: String { KeyMap.settingPrefix + rawValue }

    /// The command a key of the default table names in a view, such as "Space" in History: play.
    public static func named(_ name: String, in view: KeyView) -> KeyCommand? {
        allCases.first { $0.name == name && $0.spec.scope.acts(in: view) }
    }
}

/// One row of the Keyboard table: its ID, its title on the sheet, and the commands it holds.
public struct KeyRow: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let group: KeyGroup
    public let commands: [KeyCommand]

    /// The 30 rows, K1 to K30.
    public static let all: [KeyRow] = titles.map { id, title, group in
        KeyRow(id: id, title: title, group: group, commands: KeyCommand.allCases.filter { $0.spec.row == id })
    }

    static let titles: [(String, String, KeyGroup)] = [
        ("K1", "Search and commands", .navigate), ("K2", "Next session that needs you", .navigate),
        ("K3", "Move between nodes", .navigate), ("K4", "Next or previous by priority", .navigate),
        ("K5", "Filter by project", .navigate), ("K6", "Fit everything", .navigate),
        ("K7", "Zoom in or out", .navigate), ("K8", "Follow live", .navigate),
        ("K9", "Allow", .act), ("K10", "Always allow", .act), ("K11", "Deny", .act), ("K12", "Reply in chat", .act),
        ("K13", "Reference the focused node", .act), ("K14", "Interrupt the session", .act), ("K15", "Copy name or path", .act),
        ("K16", "Quick Look", .view), ("K17", "Open in inspector", .view), ("K18", "Show or hide inspector", .view),
        ("K19", "Close", .view), ("K20", "Graph", .view), ("K21", "History", .view), ("K22", "This sheet", .view),
        ("K23", "Settings", .view),
        ("K24", "Play or pause", .history), ("K25", "Step one event", .history),
        ("K26", "Previous or next wait or error", .history), ("K27", "Slower or faster", .history),
        ("K28", "Show Halo", .anyApp), ("K29", "Answer the newest request", .anyApp),
        ("K30", "New session", .view),
    ]

    public static func row(_ id: String) -> KeyRow? { all.first { $0.id == id } }
}

// MARK: - The map

/// The one table of keys. Menus, tooltips, the shortcuts sheet and the window's key router all read it.
/// A key the person changed lives in the setting "shortcuts.<command>". Every other key is the default.
public struct KeyMap: Sendable, Equatable {
    public static let settingPrefix = "shortcuts."
    public static let standard = KeyMap()

    private var changed: [KeyCommand: KeyChord] = [:]

    public init() {}

    /// The keys of the settings table. A missing or unreadable value keeps the default.
    public init(settings: [String: SettingValue]) {
        for command in KeyCommand.allCases {
            guard case .text(let text)? = settings[command.settingKey], let chord = KeyChord(text),
                  chord != command.defaultChord else { continue }
            changed[command] = chord
        }
    }

    public func chord(_ command: KeyCommand) -> KeyChord { changed[command] ?? command.defaultChord }

    /// The key as menus, tooltips and the sheet write it, such as "⌥⌘↩".
    public func label(_ command: KeyCommand) -> String { chord(command).text }

    /// A control's tooltip: its title and its key, such as "Allow (⌘↩)".
    public func tooltip(_ command: KeyCommand, title: String? = nil) -> String {
        "\(title ?? command.title.replacingOccurrences(of: "…", with: "")) (\(label(command)))"
    }

    /// A chart's text with the person's keys in place of the defaults it names,
    /// such as "This command needs a click or ⌥⌘↩".
    public func naming(_ text: String) -> String {
        let named = Dictionary(uniqueKeysWithValues: [KeyCommand.allow, .allowAlways, .deny].map { ($0.name, label($0)) })
        return text.split(separator: " ", omittingEmptySubsequences: false)
            .map { named[String($0)] ?? String($0) }
            .joined(separator: " ")
    }

    /// The commands whose key the person changed.
    public var remapped: Set<KeyCommand> { Set(changed.keys) }

    /// The command a press runs in a view of the window. Keys of any app are KeyboardShortcuts' to take.
    /// When two commands clash, the first row of the table wins, and Settings flags the clash.
    public func command(for chord: KeyChord, in view: KeyView) -> KeyCommand? {
        KeyCommand.allCases.first { self.chord($0) == chord && $0.spec.scope.acts(in: view) }
    }

    /// The other commands that share the command's key in a place where both act.
    public func conflicts(of command: KeyCommand) -> [KeyCommand] {
        let mine = chord(command)
        return KeyCommand.allCases.filter { other in
            other != command && chord(other) == mine && other.spec.scope.overlaps(command.spec.scope)
        }
    }

    /// Every command that clashes with another.
    public var conflicted: Set<KeyCommand> { Set(KeyCommand.allCases.filter { !conflicts(of: $0).isEmpty }) }

    /// The setting that binds a key to a command.
    public static func setting(_ command: KeyCommand, _ chord: KeyChord) -> Setting {
        Setting(key: command.settingKey, value: .text(chord.text))
    }

    /// Reset all: the settings that put every changed key back to its default.
    public func resetAll() -> [Setting] {
        KeyCommand.allCases.filter(remapped.contains).map { Self.setting($0, $0.defaultChord) }
    }

    /// The map after one more binding, as Settings shows it before the World confirms it.
    public func binding(_ command: KeyCommand, to chord: KeyChord) -> KeyMap {
        var next = self
        next.changed[command] = chord == command.defaultChord ? nil : chord
        return next
    }
}

extension EnvironmentValues {
    /// The current keys, for every view that shows a key in a hint or a tooltip.
    @Entry public var keyMap = KeyMap.standard
}

// MARK: - Chords

/// A key with its modifiers, written as the Keyboard table writes it: "⌘K", "⇧⌘C", "⌥⌘↩", "Space", "esc".
/// Modifiers come in Apple's order, ⌃⌥⇧⌘, then the key.
public struct KeyChord: Hashable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public var key: String
    public var modifiers: Modifiers

    static let marks: [(Modifiers, Character)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]

    public init(_ key: String, _ modifiers: Modifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Reads a chord such as "⇧⌘C". Nil for text with no key after the modifiers.
    public init?(_ text: String) {
        var modifiers: Modifiers = []
        var rest = Substring(text)
        while let first = rest.first, let mark = Self.marks.first(where: { $0.1 == first }) {
            modifiers.insert(mark.0)
            rest = rest.dropFirst()
        }
        guard !rest.isEmpty else { return nil }
        self.init(String(rest), modifiers)
    }

    /// The modifier marks, one per modifier.
    public var marks: [String] { Self.marks.filter { modifiers.contains($0.0) }.map { String($0.1) } }

    public var text: String { marks.joined() + key }
    public var description: String { text }

    /// The key caps the sheet draws: each modifier, then the key.
    public var caps: [String] { marks + [key] }

    /// A key with ⌘ or ⌃, or esc. A text field takes every other key first: Space, arrows, @ and brackets type there.
    public var isCommand: Bool { modifiers.contains(.command) || modifiers.contains(.control) || key == KeyNames.escape }
}

/// The names of keys that have no character of their own.
public enum KeyNames {
    public static let escape = "esc", space = "Space", enter = "↩", tab = "⇥", delete = "⌫", forwardDelete = "⌦"

    /// Key codes of keys without a character, by name.
    static let special: [UInt16: String] = [
        36: enter, 76: enter, 48: tab, 49: space, 51: delete, 117: forwardDelete, 53: escape,
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// Characters the table writes another way: ⌘− and ⌘+, which ⌘= also types.
    static let characters: [String: String] = ["-": "−", "=": "+"]
}

extension KeyChord {
    /// The chord of a key event. ⇧ shows for letters and keys without a character only:
    /// a shifted symbol, such as @, already names its key.
    public init?(event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp else { return nil }
        let special = KeyNames.special[event.keyCode]
        let typed = event.charactersIgnoringModifiers.map { KeyNames.characters[$0] ?? $0.uppercased() }
        guard let key = special ?? typed, !key.isEmpty else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isLetter = key.count == 1 && key.first?.isLetter == true
        var modifiers: Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift), special != nil || isLetter { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        self.init(key, modifiers)
    }

    /// The SwiftUI shortcut of a menu item or a button. Nil for a key SwiftUI cannot carry.
    public var shortcut: KeyboardShortcut? {
        Self.equivalent(key).map { KeyboardShortcut($0, modifiers: eventModifiers) }
    }

    public var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.control) { result.insert(.control) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.command) { result.insert(.command) }
        return result
    }

    public var modifierFlags: NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { result.insert(.control) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.command) { result.insert(.command) }
        return result
    }

    static let equivalents: [String: KeyEquivalent] = [
        KeyNames.enter: .return, KeyNames.tab: .tab, KeyNames.space: .space, KeyNames.delete: .delete,
        KeyNames.forwardDelete: .deleteForward, KeyNames.escape: .escape,
        "←": .leftArrow, "→": .rightArrow, "↑": .upArrow, "↓": .downArrow,
        "↖": .home, "↘": .end, "⇞": .pageUp, "⇟": .pageDown, "−": KeyEquivalent("-"),
    ]

    static func equivalent(_ key: String) -> KeyEquivalent? {
        if let known = equivalents[key] { return known }
        if let function = functionKey(key) { return KeyEquivalent(function) }
        guard key.count == 1, let character = key.lowercased().first else { return nil }
        return KeyEquivalent(character)
    }

    /// F1 to F12 as the private characters AppKit gives them.
    static func functionKey(_ key: String) -> Character? {
        guard key.hasPrefix("F"), let number = Int(key.dropFirst()), (1...12).contains(number),
              let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) else { return nil }
        return Character(scalar)
    }
}
