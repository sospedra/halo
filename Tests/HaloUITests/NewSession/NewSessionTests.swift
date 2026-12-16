#if DEBUG
import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// New session… (K30): ⌘N, K1 and the File menu open a glass sheet, and its Start sends `Intent.start` with the
/// folder, the prompt and the name (§ Chat and references, the row none yet: start).
@MainActor final class NewSessionTests: XCTestCase {
    /// The project of spritekit, the newest session of the busy World: the folder used last.
    let halo = "/Users/dev/code/halo"
    let meridian = "/Users/dev/code/meridian"
    let lantern = "/Users/dev/code/lantern"

    /// The window's sheet on a bench: an agent that can start, and a close that steps chart 12, as the app wires them.
    func sheet(on bench: KeyBench, can capabilities: Capabilities = [.start]) -> NewSessionController {
        let sheet = NewSessionController(hub: bench.hub)
        sheet.capabilities = { capabilities }
        sheet.close = { [unowned bench, unowned sheet] in step(bench, sheet, .sessionStarted) }
        return sheet
    }

    /// ⌘K, then a pick of New session, as the window runs it: the palette closes, then the command runs.
    func pickNewSession(_ bench: KeyBench, _ sheet: NewSessionController) {
        XCTAssertEqual(bench.press("⌘K"), .chart)
        XCTAssertEqual(bench.model.ui.overlay, .search)
        XCTAssertTrue(PaletteModel.search("new sess", in: bench.world).contains(.command(.newSession)))
        follow(bench, sheet) { bench.router.run(.close) }
        XCTAssertEqual(follow(bench, sheet) { bench.router.run(.newSession) }, .chart)
    }

    func test_paletteNewSessionSendsStart() async throws {
        let bench = try KeyBench("busy")
        let sheet = sheet(on: bench)
        XCTAssertFalse(PaletteModel.search("", in: bench.world).contains(.command(.newSession)), "commands need a query")

        pickNewSession(bench, sheet)
        XCTAssertEqual(bench.model.ui.overlay, .newSession)
        XCTAssertEqual(sheet.form.folder, halo)
        XCTAssertFalse(sheet.canStart, "no prompt yet")

        sheet.set(\.name, "layout-perf")
        sheet.set(\.prompt, "  Profile the layout pass\n")
        sheet.start()
        await sheet.settle()
        let start = Intent.start(ProjectID(halo), prompt: "Profile the layout pass", name: "layout-perf")
        XCTAssertEqual(bench.hub.intents, [start])
        XCTAssertEqual(sheet.status, .starting)
        sheet.start()
        await sheet.settle()
        XCTAssertEqual(bench.hub.intents, [start], "one start while the agent has not answered")

        var core = Core(bench.world)
        XCTAssertEqual(core.send(start).commands, [.start(ProjectID(halo), prompt: "Profile the layout pass", name: "layout-perf")])

        sheet.answer(.done)
        XCTAssertEqual(bench.model.ui.overlay, .none, "a start the agent took closes the sheet")
        XCTAssertEqual(sheet.status, .editing)
        XCTAssertEqual(sheet.form, NewSessionForm())
    }

    func test_newSessionUsesTheFolderSetting() async throws {
        var world = try Scenes.world("busy")
        XCTAssertEqual(NewSessionForm.fresh(in: world).folder, halo, "Last used: the project of the newest session")
        world.settings[NewSessionFolder.setting] = .text(meridian)
        XCTAssertEqual(NewSessionForm.fresh(in: world).folder, meridian, "a chosen folder")
        XCTAssertEqual(NewSessionForm.fresh(in: World(at: world.at)).folder, "", "no session and no setting: the person chooses")

        let variants: [[String: SettingValue]] = [[:], [NewSessionFolder.setting: .text(meridian)]]
        for settings in variants {
            var shown = try Scenes.world("busy")
            shown.settings = settings
            var core = Core(shown)
            let picked = core.send(.start(ProjectID(""), prompt: "hello", name: nil)).commands
            XCTAssertEqual(picked, [.start(ProjectID(NewSessionForm.fresh(in: shown).folder), prompt: "hello", name: nil)],
                           "the sheet shows the folder the core picks for a start with no folder")
        }

        let hub = RecordingHub(world)
        let sheet = NewSessionController(hub: hub)
        sheet.capabilities = { [.start] }
        sheet.open(in: world)
        XCTAssertEqual(sheet.form.folder, meridian)
        sheet.set(\.folder, lantern)
        sheet.set(\.prompt, "Write the release notes")
        sheet.start()
        await sheet.settle()
        XCTAssertEqual(hub.intents, [.start(ProjectID(lantern), prompt: "Write the release notes", name: nil)], "a folder picked in the sheet wins")
    }

    func test_newSessionHidesStartWithoutTheStartCapability() async throws {
        let bench = try KeyBench("busy")
        let sheet = sheet(on: bench, can: [.resume, .cost])
        pickNewSession(bench, sheet)
        sheet.set(\.prompt, "Profile the layout pass")
        XCTAssertFalse(sheet.offersStart)
        XCTAssertFalse(sheet.canStart)
        sheet.start()
        await sheet.settle()
        XCTAssertEqual(bench.hub.intents, [])
        XCTAssertEqual(bench.model.ui.overlay, .newSession)
    }

    func test_newSessionShowsRefusedAndUnsupportedStarts() async throws {
        let bench = try KeyBench("busy")
        let sheet = sheet(on: bench)
        pickNewSession(bench, sheet)
        sheet.set(\.prompt, "Profile the layout pass")

        bench.hub.answer = .refused("Halo is not running")
        sheet.start()
        await sheet.settle()
        XCTAssertEqual(sheet.status, .refused("Halo is not running"))

        bench.hub.answer = .accepted
        sheet.set(\.prompt, "Profile the layout pass again")
        XCTAssertEqual(sheet.status, .editing, "an edit clears the last answer")
        sheet.start()
        await sheet.settle()
        sheet.answer(.refused("The folder \(halo) does not exist."))
        XCTAssertEqual(sheet.status, .refused("The folder \(halo) does not exist."))
        XCTAssertEqual(bench.model.ui.overlay, .newSession, "a refused start keeps the sheet and the draft")
        XCTAssertEqual(sheet.form.prompt, "Profile the layout pass again")

        sheet.start()
        await sheet.settle()
        sheet.answer(.unsupported)
        XCTAssertEqual(sheet.status, .unsupported)
        sheet.answer(.done)
        XCTAssertEqual(sheet.status, .unsupported, "only a start in flight takes an answer")
        XCTAssertEqual(bench.model.ui.overlay, .newSession)
    }

    func test_K19_escClosesTheNewSessionSheetAndTheDraftWaits() throws {
        let bench = try KeyBench("busy")
        let sheet = sheet(on: bench)
        pickNewSession(bench, sheet)
        sheet.set(\.prompt, "Half a thought")
        XCTAssertEqual(bench.press("esc", typing: true), .chart)
        XCTAssertEqual(bench.model.ui.overlay, .none)

        XCTAssertEqual(follow(bench, sheet) { bench.press("⌘N") }, .chart)
        XCTAssertEqual(sheet.form.prompt, "Half a thought", "the draft waits for the next open")
        XCTAssertEqual(bench.press("⌘K", typing: true), .chart)
        XCTAssertEqual(bench.model.ui.overlay, .search, "another overlay's key replaces the sheet")
    }

    func test_K9_permissionKeysAnswerNothingWhileTheSheetIsOpen() throws {
        let bench = try KeyBench("needs-you")
        let sheet = sheet(on: bench)
        bench.model.handle(.click(NeedsYou.perf))
        pickNewSession(bench, sheet)
        XCTAssertEqual(bench.press("⌘↩", typing: true), .text, "⌘↩ submits the prompt")
        XCTAssertEqual(bench.press("⌘⌫", typing: true), .text, "⌘⌫ deletes text, not the request")
        XCTAssertEqual(bench.press("⌘↩"), .unused, "no field has focus, and the sheet still covers the request")
        XCTAssertEqual(bench.sent, [])

        XCTAssertEqual(bench.press("esc", typing: true), .chart)
        XCTAssertEqual(bench.press("⌘↩"), .done)
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
    }

    func test_K30_commandNOpensTheNewSessionSheet() throws {
        let bench = try KeyBench("busy")
        let sheet = sheet(on: bench)
        XCTAssertEqual(follow(bench, sheet) { bench.press("⌘N") }, .chart)
        XCTAssertEqual(bench.model.ui.overlay, .newSession)
        XCTAssertEqual(sheet.form.folder, halo)
        XCTAssertEqual(follow(bench, sheet) { bench.press("⌘N", typing: true) }, .chart, "its own key closes it, also from its prompt")
        XCTAssertEqual(bench.model.ui.overlay, .none)
        bench.press("⌘/")
        XCTAssertEqual(follow(bench, sheet) { bench.press("⌘N") }, .chart)
        XCTAssertEqual(bench.model.ui.overlay, .newSession, "⌘N replaces the shortcuts sheet")

        let item = AppMenus.item(.newSession, bench.store.keyMap)
        XCTAssertEqual([item.title, item.keys], ["New session…", "⌘N"])
        XCTAssertEqual(AppMenus.file, [[.newSession]], "File › New session…")
        XCTAssertEqual(ShortcutSheetModel.groups(bench.store.keyMap, query: "new session").flatMap(\.rows).map(\.id), ["K30"])
        XCTAssertTrue(SettingsTable.rows(of: .shortcuts).contains { $0.keyRow == "K30" }, "a recorder in Settings › Shortcuts")

        bench.store.bind(try XCTUnwrap(KeyChord("⌃⌥N")), to: .newSession)
        XCTAssertEqual(bench.press("esc"), .chart)
        XCTAssertEqual(bench.press("⌘N"), .unused, "the old key no longer opens it")
        XCTAssertEqual(follow(bench, sheet) { bench.press("⌃⌥N") }, .chart)
        XCTAssertEqual(bench.model.ui.overlay, .newSession)
        XCTAssertEqual(AppMenus.item(.newSession, bench.store.keyMap).keys, "⌃⌥N")
    }

    func test_K9_textFieldsTakeCommandDeleteAndCommandReturn() throws {
        let bench = try KeyBench("needs-you")
        bench.model.handle(.click(NeedsYou.perf))
        for overlay in ["⌘K", "⌘F"] {
            XCTAssertEqual(bench.press(overlay), .chart)
            for key in ["⌘⌫", "⌘↩", "⌥⌘↩"] { XCTAssertEqual(bench.press(key, typing: true), .text, "\(key) in \(overlay)") }
            XCTAssertEqual(bench.press("esc", typing: true), .chart)
        }
        bench.model.handle(.card(NeedsYou.fetch))
        XCTAssertEqual(bench.press("⌘↩", typing: true), .text, "the deny message")
        XCTAssertEqual(bench.press("⌘⌫", typing: true), .text, "the deny message")
        XCTAssertEqual(bench.sent, [])

        XCTAssertTrue(TextFieldKeys.takes(.deny, composing: false), "the settings search")
        XCTAssertFalse(TextFieldKeys.takes(.search, composing: false))
        bench.model.handle(.composer(true))
        XCTAssertEqual(bench.model.ui.focus, .composer)
        XCTAssertEqual(bench.press("⌘⌫", typing: true), .text, "⌘⌫ edits the composer")
        XCTAssertEqual(bench.sent, [])
        XCTAssertEqual(bench.press("⌘↩", typing: true), .done, "⌘↩ in the composer allows the request of its session")
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
    }

    func test_K1_paletteFieldDeletesAndSubmitsWithTheRequestKeys() throws {
        let world = try Scenes.world("needs-you")
        var picked: [PaletteItem] = []
        let palette = SearchPalette(mode: .search, world: world) { picked.append($0) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: palette.environment(\.colorScheme, .dark))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        settle()
        let field = try XCTUnwrap(textFields(in: try XCTUnwrap(window.contentView)).first)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("web", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()

        TextFieldKeys.type(try key("\u{7F}", code: 51, in: window), in: window)
        settle()
        XCTAssertEqual(editor.string, "", "⌘⌫ deletes to the start of the line")
        TextFieldKeys.type(try key("\r", code: 36, in: window), in: window)
        settle()
        XCTAssertEqual(picked, Array(PaletteModel.search("", in: world).prefix(1)), "⌘↩ submits the field: the first row of the cleared query")
    }

    /// Renders the sheet into .build/new-session/: ready to start, refused, and with no agent that can start.
    func test_rendersTheNewSessionSheet() throws {
        let bench = try KeyBench("busy")
        let ready = sheet(on: bench)
        pickNewSession(bench, ready)
        ready.set(\.name, "layout-perf")
        ready.set(\.prompt, "Profile the layout pass and list the three slowest steps")
        let refused = sheet(on: bench)
        refused.open(in: bench.world)
        refused.set(\.prompt, "Profile the layout pass")
        refused.start()
        refused.answer(.refused("The folder \(halo) does not exist."))
        let unable = sheet(on: bench, can: [])
        unable.open(in: bench.world)
        for (name, controller) in [("ready", ready), ("refused", refused), ("unable", unable)] {
            let view = ZStack(alignment: .top) {
                Tokens.Sky.tone.color
                NewSessionSheet(controller: controller, close: {}).padding(.top, Metrics.NewSession.top)
            }
            let image = try SettingsRenderTests.drawn(view, Scenes.board)
            XCTAssertGreaterThan(image.width, 0)
            try Checkout.writePNG(image, to: Checkout.build.appending(path: "new-session/\(name).png"))
        }
    }
}

/// Runs a key or a command and lets the sheet follow chart 12, as the window's reconcile does.
@MainActor @discardableResult
private func follow(_ bench: KeyBench, _ sheet: NewSessionController, _ action: () -> KeyOutcome) -> KeyOutcome {
    let before = bench.model.ui
    let outcome = action()
    sheet.follow(bench.model.ui, from: before, in: bench.world)
    return outcome
}

/// Lets AppKit and SwiftUI handle what is queued.
@MainActor private func settle() {
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
}

@MainActor private func textFields(in view: NSView) -> [NSTextField] {
    view.subviews.flatMap { sub in [sub as? NSTextField].compactMap { $0 } + textFields(in: sub) }
}

/// A key with ⌘, as the window gets it.
@MainActor private func key(_ characters: String, code: UInt16, in window: NSWindow) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
    ))
}

/// Steps chart 12 and lets the sheet follow it, as the window's reconcile does.
@MainActor private func step(_ bench: KeyBench, _ sheet: NewSessionController, _ event: UIEvent) {
    let before = bench.model.ui
    bench.model.handle(event)
    sheet.follow(bench.model.ui, from: before, in: bench.world)
}
#endif
