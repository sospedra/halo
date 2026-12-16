#if DEBUG
import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// R16 and A12: one KeyMap holds every key, every key can change, and a changed key shows everywhere at once.
@MainActor final class KeyMapTests: XCTestCase {
    func test_A12_remappedKeyShowsInMenuTooltipAndSheet() throws {
        let bench = try KeyBench("needs-you")
        let chord = try XCTUnwrap(KeyChord("⌃⌘A"))
        bench.store.bind(chord, to: .allow)
        XCTAssertEqual(bench.sent, [.set(Setting(key: "shortcuts.allow", value: .text("⌃⌘A")))])

        // The World confirms the change, and the copy the window keeps reads it back.
        var patch = WorldPatch(at: bench.world.at)
        patch.settings = ["shortcuts.allow": .text("⌃⌘A")]
        let confirmed = SettingsStore()
        confirmed.show(bench.world)
        confirmed.apply(patch, to: bench.world)
        let keyMap = confirmed.keyMap
        XCTAssertEqual(keyMap, bench.store.keyMap)

        let item = AppMenus.item(.allow, keyMap)
        XCTAssertEqual(item.keys, "⌃⌘A")
        XCTAssertEqual(item.shortcut, KeyboardShortcut("a", modifiers: [.control, .command]))
        XCTAssertTrue(AppMenus.all.flatMap { $0.flatMap { $0 } }.contains(.allow))

        // The card buttons, the toolbar and the inspector footer build their tooltips with this call.
        XCTAssertEqual(keyMap.tooltip(.allow), "Allow (⌃⌘A)")
        XCTAssertEqual(keyMap.tooltip(.deny), "Deny (⌘⌫)")

        let row = try XCTUnwrap(ShortcutSheetModel.groups(keyMap).flatMap(\.rows).first { $0.id == "K9" })
        XCTAssertEqual(row.caps, [["⌃", "⌘", "A"]])

        bench.model.handle(.click(NeedsYou.perf))
        XCTAssertEqual(bench.press("⌘↩"), .unused, "the old key no longer allows")
        XCTAssertEqual(bench.press("⌃⌘A"), .done)
        XCTAssertEqual(bench.sent.last, .decide(NeedsYou.fetch, .allow(confirmed: false)))
    }

    func test_R16_everyActionHasAKeyAMenuItemAndASheetRow() {
        XCTAssertEqual(KeyRow.all.map(\.id), (1...30).map { "K\($0)" })
        XCTAssertTrue(KeyRow.all.allSatisfy { !$0.commands.isEmpty })
        XCTAssertEqual(Set(KeyRow.all.flatMap(\.commands)), Set(KeyCommand.allCases))
        let menus = AppMenus.all.flatMap { $0.flatMap { $0 } }
        XCTAssertEqual(menus.count, KeyCommand.allCases.count, "one item per command")
        XCTAssertEqual(Set(menus), Set(KeyCommand.allCases))
        XCTAssertTrue(KeyMap.standard.conflicted.isEmpty, "the Keyboard table has no clash")
    }

    func test_R16_defaultKeysAreTheKeyboardTable() {
        let labels = Dictionary(uniqueKeysWithValues: KeyRow.all.map { ($0.id, $0.commands.map(KeyMap.standard.label)) })
        let table: [String: [String]] = [
            "K1": ["⌘K"], "K2": ["⌘J"], "K3": ["←", "→", "↑", "↓"], "K4": ["⇥", "⇧⇥"], "K5": ["⌘F"], "K6": ["⌘0"],
            "K7": ["⌘+", "⌘−"], "K8": ["⌘L"], "K9": ["⌘↩"], "K10": ["⌥⌘↩"], "K11": ["⌘⌫"], "K12": ["⌘R"], "K13": ["@"],
            "K14": ["⌘."], "K15": ["⇧⌘C"], "K16": ["Space"], "K17": ["↩"], "K18": ["⌘I"], "K19": ["esc"], "K20": ["⌘1"],
            "K21": ["⌘2"], "K22": ["⌘/"], "K23": ["⌘,"], "K24": ["Space"], "K25": ["←", "→"], "K26": ["⇧←", "⇧→"],
            "K27": ["[", "]"], "K28": ["⌥⌘H"], "K29": ["⌥⌘J"], "K30": ["⌘N"],
        ]
        XCTAssertEqual(labels, table)
    }

    func test_R16_everyKeyCanBeChangedThroughSettings() throws {
        let bench = try KeyBench()
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789,./;'"
        let fresh = Dictionary(uniqueKeysWithValues: zip(KeyCommand.allCases, letters).map { command, letter in
            (command, KeyChord(String(letter), [.control, .option]))
        })
        for (command, chord) in fresh { bench.store.bind(chord, to: command) }
        XCTAssertEqual(bench.sent.count, KeyCommand.allCases.count)
        for (command, chord) in fresh {
            XCTAssertEqual(bench.store.keyMap.chord(command), chord, command.rawValue)
            let view: KeyView = command.spec.scope == .history ? .history : .graph
            let expected = command.spec.scope == .anyApp ? nil : command
            XCTAssertEqual(bench.store.keyMap.command(for: chord, in: view), expected, command.rawValue)
            XCTAssertNotEqual(bench.store.keyMap.command(for: command.defaultChord, in: view), command, command.rawValue)
        }
    }

    func test_chordsReadAndWriteAsTheKeyboardTableDoes() throws {
        XCTAssertEqual(KeyChord("⇧⌘C"), KeyChord("C", [.shift, .command]))
        XCTAssertEqual(KeyChord("⌥⌘↩")?.caps, ["⌥", "⌘", "↩"])
        XCTAssertEqual(KeyChord("Space")?.text, "Space")
        XCTAssertNil(KeyChord("⌘"))
        let events: [(NSEvent?, String)] = [
            (keyEvent("=", code: 24, .command), "⌘+"), (keyEvent("-", code: 27, .command), "⌘−"),
            (keyEvent("@", code: 19, .shift), "@"), (keyEvent("\t", code: 48, .shift), "⇧⇥"),
            (keyEvent("\u{F702}", code: 123, .shift), "⇧←"), (keyEvent("\r", code: 36, [.option, .command]), "⌥⌘↩"),
            (keyEvent("\u{7F}", code: 51, .command), "⌘⌫"), (keyEvent("k", code: 40, .command), "⌘K"),
            (keyEvent("\u{1B}", code: 53), "esc"), (keyEvent(" ", code: 49), "Space"),
        ]
        for (event, text) in events {
            XCTAssertEqual(try XCTUnwrap(event).flatMap(KeyChord.init(event:))?.text, text)
        }
    }

    func test_A12_aRiskyHintNamesTheChangedAlwaysAllowKey() throws {
        let keyMap = KeyMap.standard.binding(.allowAlways, to: try XCTUnwrap(KeyChord("⌃⌥A")))
        XCTAssertEqual(keyMap.naming("This command needs a click or ⌥⌘↩"), "This command needs a click or ⌃⌥A")
        XCTAssertEqual(KeyMap.standard.naming("This command needs a click or ⌥⌘↩"), "This command needs a click or ⌥⌘↩")
    }

    func test_aChordBecomesTheShortcutOfAMenuItem() {
        XCTAssertEqual(KeyChord("⌘↩")?.shortcut, KeyboardShortcut(.return, modifiers: .command))
        XCTAssertEqual(KeyChord("⌘−")?.shortcut, KeyboardShortcut("-", modifiers: .command))
        XCTAssertEqual(KeyChord("Space")?.shortcut, KeyboardShortcut(.space, modifiers: []))
        XCTAssertEqual(KeyChord("⇧⌘C")?.shortcut, KeyboardShortcut("c", modifiers: [.shift, .command]))
    }
}
#endif
