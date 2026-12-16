import SwiftUI

/// One item of the app menus: the command's title and its key from the KeyMap.
public struct MenuItem: Identifiable {
    public let command: KeyCommand
    public let title: String
    /// The key as the menu shows it, such as "⌥⌘↩".
    public let keys: String
    public let shortcut: KeyboardShortcut?

    public var id: KeyCommand { command }
}

/// The app menus. Every command of the KeyMap has one item, so every key shows in a menu.
/// The app draws these sections, each between dividers.
public enum AppMenus {
    public static let app: [[KeyCommand]] = [[.settings]]
    public static let file: [[KeyCommand]] = [[.newSession]]
    public static let view: [[KeyCommand]] = [[.graph, .history], [.inspector, .filter], [.fit, .zoomIn, .zoomOut, .live]]
    public static let go: [[KeyCommand]] = [[.search, .needsYou], [.next, .previous], [.left, .right, .up, .down], [.close]]
    public static let node: [[KeyCommand]] = [
        [.allow, .allowAlways, .deny], [.open, .quickLook, .reply, .reference], [.interrupt, .copy],
    ]
    public static let history: [[KeyCommand]] = [[.play], [.stepBack, .stepForward], [.previousMark, .nextMark], [.slower, .faster]]
    public static let window: [[KeyCommand]] = [[.showHalo, .newestRequest]]
    public static let help: [[KeyCommand]] = [[.shortcuts]]

    /// Every menu, as the menu bar orders them.
    public static let all: [[[KeyCommand]]] = [app, file, view, go, node, history, window, help]

    public static func items(_ sections: [[KeyCommand]], _ keyMap: KeyMap) -> [[MenuItem]] {
        sections.map { section in section.map { item($0, keyMap) } }
    }

    public static func item(_ command: KeyCommand, _ keyMap: KeyMap) -> MenuItem {
        let chord = keyMap.chord(command)
        return MenuItem(command: command, title: command.title, keys: chord.text, shortcut: chord.shortcut)
    }
}
