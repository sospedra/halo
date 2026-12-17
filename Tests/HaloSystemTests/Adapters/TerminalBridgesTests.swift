import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Every bridge runs on a written process table, fake apps and fake runners. No test drives a real terminal.
final class TerminalBridgesTests: XCTestCase {
    static let rexBlock = "block:0193a1c2-0000-7000-8000-00000000f92a"
    static let rexServer = "unix:///tmp/rex/server.sock"
    static let rexEnvironment = [
        "REX_BLOCK": rexBlock, "REX_SERVER": rexServer, "REX_BIN_DIR": "/Applications/Rex.app/Contents/MacOS", "TERM_PROGRAM": "rex",
    ]
    static let rexPlace = """
        {"session_id": "session:s1", "block": {"block_id": "\(rexBlock)", "window_id": "window:w2", "owner": "client:c3"}}
        """

    private func rexDesk(failing: Set<String> = []) -> Desk {
        var desk = Desk()
        desk.commands = FakeCommands(outputs: ["inspect": Self.rexPlace], failing: failing)
        desk.sessionUnderServer(["REX_SERVER": Self.rexServer], environment: Self.rexEnvironment)
        desk.apps.run(RexBridge.app)
        return desk
    }

    // MARK: - Finding

    func test_sessionInAnyTerminalGetsAReference() async {
        let underApp = [
            "com.apple.Terminal": "apple-terminal", "com.googlecode.iterm2": "iterm2",
            "com.mitchellh.ghostty": "app", "dev.warp.Warp-Stable": "app", "org.alacritty": "app",
            "net.kovidgoyal.kitty": "app", "com.example.unknown-terminal": "app",
        ]
        for (bundle, bridge) in underApp {
            let desk = Desk()
            desk.sessionUnderApp(bundle)
            let ref = await desk.locate()
            XCTAssertEqual(ref?.bridge, bridge, bundle)
            XCTAssertEqual(ref?.tty, Desk.tty, bundle)
        }
        for editor in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] {
            let desk = Desk()
            desk.sessionUnderHelper(of: editor)
            let ref = await desk.locate()
            XCTAssertEqual(ref, TerminalRef(bridge: "app", tty: Desk.tty, handle: editor))
        }

        let adopted = Desk()
        adopted.sessionUnderServer(environment: ["TERM_PROGRAM": "iTerm.app"])
        let iTerm = await adopted.locate()
        XCTAssertEqual(iTerm, TerminalRef(bridge: "iterm2", tty: Desk.tty))

        let rex = await rexDesk().locate()
        XCTAssertEqual(rex?.bridge, "rex")
        XCTAssertEqual(rex?.tty, Desk.tty)

        let wezterm = Desk()
        wezterm.sessionUnderApp(WezTermBridge.app, environment: ["WEZTERM_PANE": "7"])
        let pane = await wezterm.locate()
        XCTAssertEqual(pane?.bridge, "wezterm")
    }

    func test_findingASessionRunsNoScriptAndNoCommand() async {
        for bundle in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"] {
            let desk = Desk()
            desk.sessionUnderApp(bundle)
            _ = await desk.locate()
            XCTAssertTrue(desk.scripts.calls.isEmpty, bundle)
            XCTAssertTrue(desk.commands.calls.isEmpty, bundle)
        }
        let rex = rexDesk()
        _ = await rex.locate()
        XCTAssertTrue(rex.commands.calls.isEmpty)
    }

    func test_backgroundSessionGetsNoReference() async {
        let noTerminal = Desk()
        noTerminal.processes.add(540, parent: 1, environment: Self.rexEnvironment)
        noTerminal.processes.add(Desk.session, parent: 540, environment: Self.rexEnvironment)
        let detached = await noTerminal.locate()
        XCTAssertNil(detached)

        let ownPseudoTerminal = Desk()
        ownPseudoTerminal.processes.add(540, parent: 1, environment: Self.rexEnvironment)
        ownPseudoTerminal.processes.add(541, parent: 540, environment: Self.rexEnvironment)
        ownPseudoTerminal.processes.add(Desk.session, parent: 541, tty: "/dev/ttys019", environment: Self.rexEnvironment)
        let hosted = await ownPseudoTerminal.locate()
        XCTAssertNil(hosted, "the pane that started the background service is not the session's terminal")
    }

    func test_sessionThatHaloStartedHasNoTerminalApp() async {
        let desk = Desk()
        desk.apps.run("com.apple.Terminal", as: 500)
        desk.processes.add(500, parent: 1)
        desk.processes.add(900, parent: 500, tty: "/dev/ttys001")
        desk.processes.add(Desk.session, parent: 900, tty: Desk.tty)
        let ref = await desk.locate()
        XCTAssertNil(ref)
    }

    func test_editorStartedFromARexPaneIsNotThatPane() async {
        let desk = Desk()
        desk.apps.run("com.microsoft.VSCode", as: 500)
        desk.processes.add(500, parent: 1, environment: Self.rexEnvironment)
        desk.processes.add(510, parent: 500, environment: Self.rexEnvironment)
        desk.processes.add(Desk.session, parent: 510, tty: Desk.tty, environment: Self.rexEnvironment)
        let ref = await desk.locate()
        XCTAssertEqual(ref, TerminalRef(bridge: "app", tty: Desk.tty, handle: "com.microsoft.VSCode"))
    }

    func test_walkUpTheParentsEndsOnALoop() async {
        let desk = Desk()
        desk.processes.add(700, parent: 701, tty: Desk.tty)
        desk.processes.add(701, parent: 700, tty: Desk.tty)
        let ref = await desk.locate(700)
        XCTAssertNil(ref)
    }

    // MARK: - Focus

    func test_focusFallsBackToTheOwningApp() async {
        let terminals = ["com.mitchellh.ghostty", "dev.warp.Warp-Stable", "org.alacritty", "net.kovidgoyal.kitty", "com.example.unknown-terminal"]
        for bundle in terminals {
            let desk = Desk()
            desk.sessionUnderApp(bundle)
            let focused = await focusFound(on: desk)
            XCTAssertTrue(focused, bundle)
            XCTAssertEqual(desk.apps.activated, [bundle])
        }
        for editor in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] {
            let desk = Desk()
            desk.sessionUnderHelper(of: editor)
            let focused = await focusFound(on: desk)
            XCTAssertTrue(focused, editor)
            XCTAssertEqual(desk.apps.activated, [editor])
        }

        let rex = rexDesk(failing: ["focus"])
        let rexFocused = await focusFound(on: rex)
        XCTAssertTrue(rexFocused)
        XCTAssertEqual(rex.apps.activated, [RexBridge.app])

        var wezterm = Desk()
        wezterm.commands = FakeCommands(failing: ["activate-pane"])
        wezterm.sessionUnderApp(WezTermBridge.app, environment: ["WEZTERM_PANE": "7"])
        let weztermFocused = await focusFound(on: wezterm)
        XCTAssertTrue(weztermFocused)
        XCTAssertEqual(wezterm.apps.activated, [WezTermBridge.app])
    }

    func test_focusFailsWhenTheAppIsGone() async {
        let desk = Desk()
        let focused = await desk.focus(TerminalRef(bridge: "app", tty: Desk.tty, handle: "com.mitchellh.ghostty"))
        XCTAssertFalse(focused)
        XCTAssertEqual(desk.apps.activated, [])
    }

    func test_rexSessionFocusesItsPane() async throws {
        let desk = rexDesk()
        let ref = try await desk.found()

        let focused = await desk.focus(ref)

        let rex = ["/Applications/Rex.app/Contents/MacOS/rex", "--autostart=false", "-S", Self.rexServer]
        XCTAssertTrue(focused)
        XCTAssertEqual(desk.commands.calls, [
            rex + ["block", "inspect", Self.rexBlock, "--json"],
            rex + ["focus", "-s", Self.rexBlock, Self.rexBlock],
            rex + ["-C", "client:c3", "do", "session.select", "session_id=session:s1", "window_id=window:w2"],
        ])
        XCTAssertEqual(desk.apps.activated, [RexBridge.app])
    }

    func test_rexPaneThatNoAppShowsStillTakesFocus() async throws {
        let desk = rexDesk(failing: ["inspect"])
        let ref = try await desk.found()

        let focused = await desk.focus(ref)

        XCTAssertTrue(focused)
        XCTAssertEqual(desk.commands.calls.map { $0.dropFirst(4).first }, ["block", "focus"])
    }

    func test_rexWithoutItsToolFolderRunsRexByName() async throws {
        var desk = Desk()
        desk.commands = FakeCommands()
        desk.sessionUnderServer(environment: ["REX_BLOCK": Self.rexBlock])
        let ref = try await desk.found()

        _ = await desk.focus(ref)

        XCTAssertEqual(desk.commands.calls.last, ["/usr/bin/env", "rex", "--autostart=false", "focus", "-s", Self.rexBlock, Self.rexBlock])
    }

    func test_weztermSessionActivatesItsPane() async throws {
        let desk = Desk()
        desk.sessionUnderApp(WezTermBridge.app, environment: [
            "WEZTERM_PANE": "7", "WEZTERM_UNIX_SOCKET": "/tmp/wezterm/gui-sock-500", "WEZTERM_EXECUTABLE_DIR": "/Applications/WezTerm.app/Contents/MacOS",
        ])
        let ref = try await desk.found()

        let focused = await desk.focus(ref)

        XCTAssertTrue(focused)
        XCTAssertEqual(desk.commands.calls, [[
            "/usr/bin/env", "WEZTERM_UNIX_SOCKET=/tmp/wezterm/gui-sock-500", "/Applications/WezTerm.app/Contents/MacOS/wezterm",
            "cli", "--no-auto-start", "activate-pane", "--pane-id", "7",
        ]])
        XCTAssertEqual(desk.apps.activated, [WezTermBridge.app])
    }

    func test_appleTerminalsStillFocusTheExactTab() async throws {
        let cases = [("com.apple.Terminal", "apple-terminal", "terminal-focus"), ("com.googlecode.iterm2", "iterm2", "iterm2-focus")]
        for (bundle, bridge, script) in cases {
            var desk = Desk()
            desk.scripts = FakeScriptRunner(["is-running": "true", script: "true"])
            desk.sessionUnderApp(bundle)
            let ref = try await desk.found()

            let focused = await desk.focus(ref)

            XCTAssertEqual(ref, TerminalRef(bridge: bridge, tty: Desk.tty))
            XCTAssertTrue(focused, bundle)
            XCTAssertEqual(desk.scripts.calls, [.init(script: "is-running", arguments: [bundle]), .init(script: script, arguments: [Desk.tty])])
            XCTAssertEqual(desk.apps.activated, [], "the script brings its own app to the front")
        }
    }

    func test_refusedAutomationStillActivatesTheApp() async throws {
        for bundle in ["com.apple.Terminal", "com.googlecode.iterm2"] {
            var desk = Desk()
            desk.scripts = FakeScriptRunner(["is-running": "true"])
            desk.sessionUnderApp(bundle)
            let ref = try await desk.found()

            let focused = await desk.focus(ref)

            XCTAssertTrue(focused, bundle)
            XCTAssertEqual(desk.scripts.calls.count, 2, "macOS refused the focus script")
            XCTAssertEqual(desk.apps.activated, [bundle])
        }
    }

    func test_tabThatIsGoneStillActivatesTheApp() async throws {
        var desk = Desk()
        desk.scripts = FakeScriptRunner(["is-running": "true", "terminal-focus": "false"])
        desk.sessionUnderApp("com.apple.Terminal")
        let ref = try await desk.found()

        let focused = await desk.focus(ref)

        XCTAssertTrue(focused)
        XCTAssertEqual(desk.apps.activated, ["com.apple.Terminal"])
    }

    func test_noNewBridgeTypesIntoATerminal() async throws {
        let desk = rexDesk()
        let ref = try await desk.found()
        for bridge in desk.bridges where bridge.id != "apple-terminal" && bridge.id != "iterm2" {
            let typed = await bridge.type("ls", into: ref)
            XCTAssertFalse(typed, bridge.id)
        }
        XCTAssertTrue(desk.commands.calls.isEmpty)
    }

    func test_bridgesAreAskedPanesFirstAndTheAppLast() {
        XCTAssertEqual(Desk().bridges.map(\.id), ["rex", "wezterm", "apple-terminal", "iterm2", "app"])
    }

    // MARK: - The real process table

    /// The test's own process: its parent is real, and it has no entry for a PID that does not exist.
    func test_darwinReaderReadsTheParentOfAProcess() {
        let reader = DarwinProcessReader()
        XCTAssertEqual(reader.parent(of: getpid()), getppid())
        XCTAssertNil(reader.parent(of: Int32.max))
        XCTAssertEqual(reader.environment(of: Int32.max), [:])
    }

    private func focusFound(on desk: Desk) async -> Bool {
        guard let ref = await desk.locate() else { return false }
        return await desk.focus(ref)
    }
}
