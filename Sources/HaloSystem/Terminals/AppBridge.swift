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
