import Foundation
import HaloKit

/// WezTerm, through `wezterm cli activate-pane`, which needs no setup. A pane names itself in WEZTERM_PANE.
/// The command selects the pane and its tab. Then the app comes to the front.
public struct WezTermBridge: TerminalBridge {
    public static let app = "com.github.wez.wezterm"

    public let id = "wezterm"
    private let runner: any CommandRunner
    private let probe: TerminalProbe

    public init(runner: any CommandRunner = Subprocess(timeout: .seconds(5)), probe: TerminalProbe = TerminalProbe()) {
        self.runner = runner
        self.probe = probe
    }

    public func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        guard let seat = probe.seat(of: pid), let pane = seat.set("WEZTERM_PANE") else { return nil }
        let tool = seat.value("WEZTERM_EXECUTABLE_DIR").map { $0 + "/wezterm" }
        let handle = PaneHandle(pane: pane, tool: tool, server: seat.value("WEZTERM_UNIX_SOCKET"), app: seat.app ?? Self.app)
        return TerminalRef(bridge: id, tty: seat.tty, handle: handle.text)
    }

    public func focus(_ ref: TerminalRef) async -> Bool {
        guard let handle = PaneHandle(ref, bridge: id) else { return false }
        let activate = TerminalCommand(tool: handle.tool, named: "wezterm", ["cli", "--no-auto-start", "activate-pane", "--pane-id", handle.pane])
        let selected = await runner.succeeds(activate.with("WEZTERM_UNIX_SOCKET", handle.server))
        let activated = await probe.activate(handle.app)
        return selected || activated
    }

    public func type(_ text: String, into ref: TerminalRef) async -> Bool { false }
}
