import Foundation
import HaloKit

/// Every other terminal: Ghostty, Warp, Alacritty, kitty, VS Code, Cursor and an app Halo does not know.
/// None selects a tab from outside without setup, so the bridge brings the app that owns the session's
/// process tree to the front.
public struct AppBridge: TerminalBridge {
    public let id = "app"
    private let probe: TerminalProbe

    public init(probe: TerminalProbe = TerminalProbe()) {
        self.probe = probe
    }

    /// The handle is the bundle identifier of the app.
    public func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        guard let seat = probe.seat(of: pid), let app = seat.app else { return nil }
        return TerminalRef(bridge: id, tty: seat.tty, handle: app)
    }

    public func focus(_ ref: TerminalRef) async -> Bool {
        guard ref.bridge == id else { return false }
        return await probe.activate(ref.handle)
    }

    public func type(_ text: String, into ref: TerminalRef) async -> Bool { false }
}

/// Every terminal bridge, in the order Halo asks them. The first that knows the session's process answers:
/// the terminals with an exact tab or pane, then the app that owns the process tree.
public enum Terminals {
    public struct Runners: Sendable {
        public var scripts: any ScriptRunner = OsaScriptRunner()
        public var commands: any CommandRunner = Subprocess(timeout: .seconds(5))

        public init() {}
    }

    public static func bridges(probe: TerminalProbe = TerminalProbe(), runners: Runners = Runners()) -> [any TerminalBridge] {
        let panes: [any TerminalBridge] = [RexBridge(runner: runners.commands, probe: probe), WezTermBridge(runner: runners.commands, probe: probe)]
        return panes + AppleTerminals.bridges(runner: runners.scripts, probe: probe) + [AppBridge(probe: probe)]
    }
}
