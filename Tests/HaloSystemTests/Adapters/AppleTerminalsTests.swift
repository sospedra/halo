import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// The bridges run on a fake script runner. No test drives a real terminal window.
final class AppleTerminalsTests: XCTestCase {
    func test_terminalLocatesTheTabThatShowsTheTTY() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-locate": "4127/2"])
        let bridge = AppleTerminalBridge.terminal(runner: runner)

        let ref = await bridge.locate(pid: 4242, tty: "/dev/ttys004")

        XCTAssertEqual(ref, TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004", handle: "4127/2"))
        XCTAssertEqual(runner.calls.map(\.script), ["is-running", "terminal-locate"])
        XCTAssertEqual(runner.calls.map(\.arguments), [["com.apple.Terminal"], ["/dev/ttys004"]])
    }

    func test_shortTTYNameIsReadAsItsDevicePath() async {
        let runner = FakeScriptRunner(["is-running": "true", "iterm2-locate": "w0t1p0:4E1B"])
        let bridge = AppleTerminalBridge.iTerm2(runner: runner)

        let ref = await bridge.locate(pid: 4242, tty: "ttys009")

        XCTAssertEqual(ref, TerminalRef(bridge: "iterm2", tty: "/dev/ttys009", handle: "w0t1p0:4E1B"))
        XCTAssertEqual(runner.calls.last?.arguments, ["/dev/ttys009"])
    }

    func test_tabThatNoWindowShowsIsNotLocated() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-locate": ""])
        let ref = await AppleTerminalBridge.terminal(runner: runner).locate(pid: 4242, tty: "/dev/ttys004")
        XCTAssertNil(ref)
    }

    func test_terminalThatDoesNotRunIsNeverScripted() async {
        let runner = FakeScriptRunner(["is-running": "false"])
        let bridge = AppleTerminalBridge.iTerm2(runner: runner)

        let ref = await bridge.locate(pid: 4242, tty: "/dev/ttys004")
        let focused = await bridge.focus(TerminalRef(bridge: "iterm2", tty: "/dev/ttys004"))

        XCTAssertNil(ref)
        XCTAssertFalse(focused)
        XCTAssertEqual(runner.calls.map(\.script), ["is-running", "is-running"])
        XCTAssertEqual(runner.calls.first?.arguments, ["com.googlecode.iterm2"])
    }

    func test_focusBringsTheTabOfTheRefToTheFront() async {
        let runner = FakeScriptRunner(["is-running": "true", "iterm2-focus": "true"])
        let bridge = AppleTerminalBridge.iTerm2(runner: runner)

        let focused = await bridge.focus(TerminalRef(bridge: "iterm2", tty: "/dev/ttys011", handle: "w0t0p0:9C2A"))

        XCTAssertTrue(focused)
        XCTAssertEqual(runner.calls.last?.script, "iterm2-focus")
        XCTAssertEqual(runner.calls.last?.arguments, ["/dev/ttys011"])
    }

    func test_focusFailsWhenTheTabIsGone() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-focus": "false"])
        let focused = await AppleTerminalBridge.terminal(runner: runner).focus(TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004"))
        XCTAssertFalse(focused)
    }

    func test_bridgeLeavesARefOfAnotherBridgeAlone() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-focus": "true", "terminal-type": "true"])
        let bridge = AppleTerminalBridge.terminal(runner: runner)
        let ref = TerminalRef(bridge: "iterm2", tty: "/dev/ttys004")

        let focused = await bridge.focus(ref)
        let typed = await bridge.type("ls", into: ref)

        XCTAssertFalse(focused)
        XCTAssertFalse(typed)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func test_typeHandsTheTextToTheScriptAsAnArgument() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-type": "true"])
        let text = #"echo "done" & say -v Alex "quoted \" text""#

        let typed = await AppleTerminalBridge.terminal(runner: runner).type(text, into: TerminalRef(bridge: "apple-terminal", tty: "/dev/ttys004"))

        XCTAssertTrue(typed)
        XCTAssertEqual(runner.calls.last?.script, "terminal-type")
        XCTAssertEqual(runner.calls.last?.arguments, ["/dev/ttys004", text])
    }

    /// A real osascript run that sends no Apple event: an app that is not installed is not running.
    func test_osascriptRunnerTreatsAMissingAppAsNotRunning() async {
        let answer = await OsaScriptRunner().run(AppleScripts.isRunning, ["com.example.halo.none"])
        XCTAssertNil(answer)
    }

    func test_bothTerminalsAreOffered() {
        XCTAssertEqual(AppleTerminals.bridges(runner: FakeScriptRunner([:])).map(\.id), ["apple-terminal", "iterm2"])
    }

    func test_locateReadsTheControllingTerminalOfThePID() async throws {
        let pid = try startUnderPseudoTerminal()
        let tty = try runCommand("/bin/ps", ["-o", "tty=", "-p", "\(pid)"])
        let runner = FakeScriptRunner(["is-running": "true", "terminal-locate": "1/1"])

        let ref = await AppleTerminalBridge.terminal(runner: runner).locate(pid: pid, tty: nil)

        XCTAssertTrue(tty.hasPrefix("ttys"), "the child has no terminal: \(tty)")
        XCTAssertEqual(ref?.tty, "/dev/" + tty)
        XCTAssertEqual(runner.calls.last?.arguments, ["/dev/" + tty])
    }

    func test_processWithoutTerminalIsNotLocated() async {
        let runner = FakeScriptRunner(["is-running": "true", "terminal-locate": "1/1"])
        let ref = await AppleTerminalBridge.terminal(runner: runner).locate(pid: 1, tty: nil)
        XCTAssertNil(ref)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    /// Starts sleep under `script`, which gives it a new pseudo-terminal. Returns the PID of sleep.
    private func startUnderPseudoTerminal() throws -> Int32 {
        let script = Process()
        script.executableURL = URL(filePath: "/usr/bin/script")
        script.arguments = ["-q", "/dev/null", "/bin/sleep", "5"]
        script.standardInput = FileHandle.nullDevice
        script.standardOutput = FileHandle.nullDevice
        try script.run()
        addTeardownBlock { script.terminate() }
        let deadline = Date.now.addingTimeInterval(2)
        while Date.now < deadline {
            if let child = children(of: script.processIdentifier).first {
                addTeardownBlock { kill(child, SIGKILL) }
                return child
            }
            usleep(20_000)
        }
        throw XCTSkip("script started no child")
    }

    private func children(of pid: Int32) -> [Int32] {
        var pids = [Int32](repeating: 0, count: 16)
        let count = pids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
        return Array(pids.prefix(Int(max(0, count))))
    }
}

/// Answers each script by its name, and records every call.
final class FakeScriptRunner: ScriptRunner, @unchecked Sendable {
    struct Call: Equatable {
        var script: String
        var arguments: [String]
    }

    private let lock = NSLock()
    private let answers: [String: String]
    private var log: [Call] = []

    init(_ answers: [String: String]) {
        self.answers = answers
    }

    var calls: [Call] { lock.withLock { log } }

    func run(_ script: AppleScript, _ arguments: [String]) async -> String? {
        lock.withLock { log.append(Call(script: script.name, arguments: arguments)) }
        return answers[script.name]
    }
}
