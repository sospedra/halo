import Foundation
import HaloKit

/// Rex, through its `rex` command line. A pane of Rex names itself in REX_BLOCK, and `rex focus` selects it.
/// `session.select` shows its session and tab in the app when the app allows remote control. Then the app comes to the front.
public struct RexBridge: TerminalBridge {
    public static let app = "com.superlogical.rex"

    public let id = "rex"
    private let runner: any CommandRunner
    private let probe: TerminalProbe

    public init(runner: any CommandRunner = Subprocess(timeout: .seconds(5)), probe: TerminalProbe = TerminalProbe()) {
        self.runner = runner
        self.probe = probe
    }

    public func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        guard let seat = probe.seat(of: pid), let block = seat.set("REX_BLOCK") else { return nil }
        let tool = seat.value("REX_BIN_DIR").map { $0 + "/rex" }
        let handle = PaneHandle(pane: block, tool: tool, server: seat.value("REX_SERVER"), app: Self.app)
        return TerminalRef(bridge: id, tty: seat.tty, handle: handle.text)
    }

    public func focus(_ ref: TerminalRef) async -> Bool {
        guard let handle = PaneHandle(ref, bridge: id) else { return false }
        let rex = RexCommands(handle)
        let place = await place(rex)
        let focused = await runner.succeeds(rex.focus)
        if let place { _ = await runner.succeeds(rex.show(place)) }
        let activated = await probe.activate(handle.app)
        return focused || activated
    }

    public func type(_ text: String, into ref: TerminalRef) async -> Bool { false }

    /// The session, tab and app that hold the pane now. A pane keeps its id when its tab moves.
    private func place(_ rex: RexCommands) async -> RexPlace? {
        guard let output = await runner.run(rex.inspect.executable, rex.inspect.arguments, in: nil), output.status == 0 else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(RexPlace.self, from: output.output)
    }
}

/// What `rex block inspect --json` says about where a pane is.
struct RexPlace: Decodable, Equatable {
    struct Block: Decodable, Equatable {
        var windowId: String?
        var owner: String?
    }

    var sessionId: String
    var block: Block
}

/// The `rex` calls of one pane. None starts a server, and each names the server of the pane.
struct RexCommands {
    let handle: PaneHandle

    init(_ handle: PaneHandle) {
        self.handle = handle
    }

    var inspect: TerminalCommand { call(["block", "inspect", handle.pane, "--json"]) }

    /// A pane's full id also names the session that holds it.
    var focus: TerminalCommand { call(["focus", "-s", handle.pane, handle.pane]) }

    func show(_ place: RexPlace) -> TerminalCommand {
        let client = place.block.owner.map { ["-C", $0] } ?? []
        let window = place.block.windowId.map { ["window_id=\($0)"] } ?? []
        return call(client + ["do", "session.select", "session_id=\(place.sessionId)"] + window)
    }

    private func call(_ arguments: [String]) -> TerminalCommand {
        let server = handle.server.map { ["-S", $0] } ?? []
        return TerminalCommand(tool: handle.tool, named: "rex", ["--autostart=false"] + server + arguments)
    }
}
