import Foundation
import HaloKit

/// Runs one AppleScript with arguments and returns what it printed. Nil when it fails.
public protocol ScriptRunner: Sendable {
    func run(_ script: AppleScript, _ arguments: [String]) async -> String?
}

/// The real runner: /usr/bin/osascript with the fixed script text and the values as arguments. No shell.
public struct OsaScriptRunner: ScriptRunner {
    private let runner: any CommandRunner

    public init(runner: any CommandRunner = Subprocess(timeout: .seconds(5))) {
        self.runner = runner
    }

    public func run(_ script: AppleScript, _ arguments: [String]) async -> String? {
        let osascript = URL(filePath: "/usr/bin/osascript")
        let output = await runner.run(osascript, ["-e", script.source, "--"] + arguments, in: nil)
        guard let output, output.status == 0 else { return nil }
        return output.text
    }
}

/// Terminal and iTerm2 as TerminalBridges, through AppleScript from the session's TTY.
public enum AppleTerminals {
    public static func bridges(runner: any ScriptRunner = OsaScriptRunner()) -> [any TerminalBridge] {
        [AppleTerminalBridge.terminal(runner: runner), AppleTerminalBridge.iTerm2(runner: runner)]
    }
}

/// One scriptable terminal app. It finds a tab by its TTY, brings it to the front, and types into it.
/// Each call first checks that the app runs, so Halo never launches a terminal.
public struct AppleTerminalBridge: TerminalBridge {
    private struct Scripts: Sendable {
        var bundle: String
        var locate: AppleScript
        var focus: AppleScript
        var type: AppleScript
    }

    public let id: String
    private let scripts: Scripts
    private let runner: any ScriptRunner

    private init(id: String, scripts: Scripts, runner: any ScriptRunner) {
        self.id = id
        self.scripts = scripts
        self.runner = runner
    }

    public static func terminal(runner: any ScriptRunner = OsaScriptRunner()) -> AppleTerminalBridge {
        let scripts = Scripts(
            bundle: "com.apple.Terminal",
            locate: AppleScripts.terminalLocate, focus: AppleScripts.terminalFocus, type: AppleScripts.terminalType
        )
        return AppleTerminalBridge(id: "apple-terminal", scripts: scripts, runner: runner)
    }

    public static func iTerm2(runner: any ScriptRunner = OsaScriptRunner()) -> AppleTerminalBridge {
        let scripts = Scripts(
            bundle: "com.googlecode.iterm2",
            locate: AppleScripts.iTermLocate, focus: AppleScripts.iTermFocus, type: AppleScripts.iTermType
        )
        return AppleTerminalBridge(id: "iterm2", scripts: scripts, runner: runner)
    }

    /// With no `tty`, the bridge reads the PID's controlling terminal.
    public func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        guard let tty = (tty ?? TerminalTTY.of(pid: pid)).map(TerminalTTY.path), await isRunning() else { return nil }
        guard let handle = await runner.run(scripts.locate, [tty]), !handle.isEmpty else { return nil }
        return TerminalRef(bridge: id, tty: tty, handle: handle)
    }

    public func focus(_ ref: TerminalRef) async -> Bool {
        guard let tty = tty(of: ref), await isRunning() else { return false }
        return await runner.run(scripts.focus, [tty]) == "true"
    }

    public func type(_ text: String, into ref: TerminalRef) async -> Bool {
        guard let tty = tty(of: ref), await isRunning() else { return false }
        return await runner.run(scripts.type, [tty, text]) == "true"
    }

    /// A reference that another bridge found is not this bridge's to use.
    private func tty(of ref: TerminalRef) -> String? {
        ref.bridge == id ? ref.tty.map(TerminalTTY.path) : nil
    }

    private func isRunning() async -> Bool {
        await runner.run(AppleScripts.isRunning, [scripts.bundle]) == "true"
    }
}
