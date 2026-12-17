import Foundation
import HaloKit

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
