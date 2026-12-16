import AppKit
import KeyboardShortcuts

/// K28 and K29, the keys of any app, through KeyboardShortcuts. The KeyMap stays the one table:
/// each change of the map sets the two shortcuts again.
@MainActor public final class GlobalKeys {
    static let names: [KeyCommand: KeyboardShortcuts.Name] = [
        .showHalo: KeyboardShortcuts.Name("showHalo"),
        .newestRequest: KeyboardShortcuts.Name("newestRequest"),
    ]

    private let press: @MainActor (KeyCommand) -> Void
    private var applied: KeyMap?
    private var listeners: [Task<Void, Never>] = []

    public init(press: @escaping @MainActor (KeyCommand) -> Void) {
        self.press = press
    }

    /// Sets the two shortcuts and listens for them.
    public func start(_ keyMap: KeyMap) {
        apply(keyMap)
        guard listeners.isEmpty else { return }
        listeners = Self.names.map { command, name in
            Task { @MainActor [weak self] in
                for await _ in KeyboardShortcuts.events(.keyDown, for: name) { self?.press(command) }
            }
        }
    }

    public func stop() {
        for listener in listeners { listener.cancel() }
        listeners = []
    }

    /// Follows a change of the KeyMap.
    public func apply(_ keyMap: KeyMap) {
        guard keyMap != applied else { return }
        applied = keyMap
        for (command, name) in Self.names {
            KeyboardShortcuts.setShortcut(Self.shortcut(keyMap.chord(command)), for: name)
        }
    }

    /// The KeyboardShortcuts form of a chord. Nil for a key it cannot register, such as @.
    public static func shortcut(_ chord: KeyChord) -> KeyboardShortcuts.Shortcut? {
        let special = KeyNames.special.filter { $0.value == chord.key }.map { Int($0.key) }.min()
        guard let code = codes[chord.key] ?? special else { return nil }
        return KeyboardShortcuts.Shortcut(KeyboardShortcuts.Key(rawValue: code), modifiers: chord.modifierFlags)
    }

    /// Key codes of the ANSI keys with a character, by the name the KeyMap writes.
    static let codes: [String: Int] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13,
        "E": 14, "R": 15, "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "+": 24, "9": 25,
        "7": 26, "−": 27, "8": 28, "0": 29, "]": 30, "O": 31, "U": 32, "[": 33, "I": 34, "P": 35, "L": 37, "J": 38,
        "'": 39, "K": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "N": 45, "M": 46, ".": 47, "`": 50,
    ]
}
