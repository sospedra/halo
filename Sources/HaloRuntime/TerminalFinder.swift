import Foundation
import HaloKit

/// Finds the terminal of each session by itself, from the session's process.
///
/// 1. It asks once: when a live session shows a process, and again when that process changes. Never on a timer.
/// 2. It asks the bridges in order. The first that knows the process answers.
/// 3. The answer returns as a measured event from provider "system". An answer the World holds sends nothing.
///
/// A session whose process no bridge knows, such as a background session, keeps no terminal. One that had a
/// terminal and was resumed in the background loses it: the answer for its new process clears it.
public actor TerminalFinder {
    public struct Options: Sendable {
        public var now: @Sendable () -> Date = Date.init
        public var newID: @Sendable () -> String = { UUID().uuidString }

        public init() {}
    }

    private let bridges: [any TerminalBridge]
    private let options: Options
    private let feed: @Sendable (Event) async -> Void
    private let looks = ChartLooks()
    private var asked: [NodeID: Int32] = [:]

    public init(bridges: [any TerminalBridge], options: Options = Options(), feed: @escaping @Sendable (Event) async -> Void) {
        self.bridges = bridges
        self.options = options
        self.feed = feed
    }

    /// Runs on the World and its patches. Subscribe to the patches before reading the World, so none is lost.
    public func run(world: World, patches: AsyncStream<WorldPatch>) async {
        await start(from: world)
        for await patch in patches { await observe(patch) }
    }

    /// Takes the World as it stands: every live session with a process.
    public func start(from world: World) async {
        for id in world.nodes.keys.sorted(by: { $0.raw < $1.raw }) {
            if let node = world.nodes[id] { await find(node) }
        }
    }

    public func observe(_ patch: WorldPatch) async {
        for id in patch.removedNodes { asked[id] = nil }
        for node in patch.nodes { await find(node) }
    }

    private func find(_ node: Node) async {
        guard let pid = unasked(node) else { return }
        asked[node.id] = pid
        let terminal = await locate(pid)
        guard terminal != node.facts.terminal else { return }
        await feed(Event(
            id: EventID("system/terminal/\(options.newID())"), at: options.now(), provider: Readings.provider,
            subject: node.id, kind: .measured(.terminal(terminal))
        ))
    }

    /// The process of a live session that no bridge was asked about yet. A session that ended keeps a PID
    /// that another process can take, so it is never asked.
    private func unasked(_ node: Node) -> Int32? {
        guard node.kind == .session || node.kind == .teammate, Readings.liveLooks.contains(looks.look(of: node)) else { return nil }
        guard let pid = node.facts.pid, asked[node.id] != pid else { return nil }
        return pid
    }

    private func locate(_ pid: Int32) async -> TerminalRef? {
        for bridge in bridges {
            if let terminal = await bridge.locate(pid: pid, tty: nil) { return terminal }
        }
        return nil
    }
}
