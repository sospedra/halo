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
    public static func bridges(runner: any ScriptRunner = OsaScriptRunner(), probe: TerminalProbe = TerminalProbe()) -> [any TerminalBridge] {
        [AppleTerminalBridge.terminal(runner: runner, probe: probe), AppleTerminalBridge.iTerm2(runner: runner, probe: probe)]
    }
}

/// One scriptable terminal app. It knows its sessions by the app above them, brings a tab to the front by its
/// TTY, and types into it. Finding a session runs no script, so macOS shows its Automation prompt at the first
/// focus. A refused prompt, or a tab that is gone, brings the app to the front.
/// Each script first checks that the app runs, so Halo never launches a terminal.
public struct AppleTerminalBridge: TerminalBridge {
    private struct Scripts: Sendable {
        var bundle: String
        /// What the app writes in TERM_PROGRAM of its sessions.
        var program: String
        var focus: AppleScript
        var type: AppleScript
    }

    public let id: String
    private let scripts: Scripts
    private let runner: any ScriptRunner
    private let probe: TerminalProbe

    private init(id: String, scripts: Scripts, runner: any ScriptRunner, probe: TerminalProbe) {
        self.id = id
        self.scripts = scripts
        self.runner = runner
        self.probe = probe
    }

    public static func terminal(runner: any ScriptRunner = OsaScriptRunner(), probe: TerminalProbe = TerminalProbe()) -> AppleTerminalBridge {
        let scripts = Scripts(
            bundle: "com.apple.Terminal", program: "Apple_Terminal",
            focus: AppleScripts.terminalFocus, type: AppleScripts.terminalType
        )
        return AppleTerminalBridge(id: "apple-terminal", scripts: scripts, runner: runner, probe: probe)
    }

    public static func iTerm2(runner: any ScriptRunner = OsaScriptRunner(), probe: TerminalProbe = TerminalProbe()) -> AppleTerminalBridge {
        let scripts = Scripts(
            bundle: "com.googlecode.iterm2", program: "iTerm.app",
            focus: AppleScripts.iTermFocus, type: AppleScripts.iTermType
        )
        return AppleTerminalBridge(id: "iterm2", scripts: scripts, runner: runner, probe: probe)
    }

    /// With no `tty`, the reference takes the controlling terminal of the PID.
    public func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        guard let seat = probe.seat(of: pid), owns(seat) else { return nil }
        return TerminalRef(bridge: id, tty: tty.map(TerminalTTY.path) ?? seat.tty)
    }

    public func focus(_ ref: TerminalRef) async -> Bool {
        guard let tty = tty(of: ref) else { return false }
        if await isRunning(), await runner.run(scripts.focus, [tty]) == "true" { return true }
        return await probe.activate(scripts.bundle)
    }

    public func type(_ text: String, into ref: TerminalRef) async -> Bool {
        guard let tty = tty(of: ref), await isRunning() else { return false }
        return await runner.run(scripts.type, [tty, text]) == "true"
    }

    /// The app is above the session. Under a server of the app that launchd adopted, the session says it in TERM_PROGRAM.
    private func owns(_ seat: TerminalSeat) -> Bool {
        guard let app = seat.app else { return seat.set("TERM_PROGRAM") == scripts.program }
        return app == scripts.bundle
    }

    /// A reference that another bridge found is not this bridge's to use.
    private func tty(of ref: TerminalRef) -> String? {
        ref.bridge == id ? ref.tty.map(TerminalTTY.path) : nil
    }

    private func isRunning() async -> Bool {
        await runner.run(AppleScripts.isRunning, [scripts.bundle]) == "true"
    }
}
