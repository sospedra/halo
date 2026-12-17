import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// A terminal bridge that knows the processes the test names. It records what it was asked.
final class ScriptedTerminal: TerminalBridge, @unchecked Sendable {
    let id: String
    let focused = Inbox<TerminalRef>()
    private let lock = NSLock()
    private var known: [Int32: TerminalRef] = [:]
    private var log: [Int32] = []

    init(_ id: String, knows pids: Int32...) {
        self.id = id
        for pid in pids { known[pid] = TerminalRef(bridge: id, tty: "/dev/ttys004", handle: "\(pid)") }
    }

    var asked: [Int32] { lock.withLock { log } }

    func ref(of pid: Int32) -> TerminalRef? { lock.withLock { known[pid] } }

    func locate(pid: Int32, tty: String?) async -> TerminalRef? {
        lock.withLock {
            log.append(pid)
            return known[pid]
        }
    }

    func focus(_ ref: TerminalRef) async -> Bool {
        focused.put(ref)
        return true
    }

    func type(_ text: String, into ref: TerminalRef) async -> Bool { false }
}

/// The finder on patches the test writes. What it feeds back is collected.
final class TerminalFinderTests: XCTestCase {
    static let lantern = NodeID("claude-code/session/lantern")

    let fed = FedEvents()

    func finder(_ bridges: [any TerminalBridge]) -> TerminalFinder {
        var options = TerminalFinder.Options()
        options.now = { day0 }
        options.newID = Counter().next
        let fed = fed
        return TerminalFinder(bridges: bridges, options: options) { fed.add($0) }
    }

    func session(_ id: NodeID = lantern, pid: Int32?, state: StatePath = "live.idle", kind: NodeKind = .session) -> Node {
        var node = Node(id: id, kind: kind, provider: ProviderID("claude-code"), project: ProjectID("/Users/dev/code/lantern"),
                        name: "lantern", state: state, since: day0)
        node.facts.pid = pid
        return node
    }

    func world(_ nodes: [Node]) -> World {
        var world = World(at: day0)
        for node in nodes { world.nodes[node.id] = node }
        return world
    }

    func patch(_ nodes: [Node]) -> WorldPatch {
        var patch = WorldPatch(at: day0)
        patch.nodes = nodes
        return patch
    }

    func test_sessionIsAskedOnceWhenItsProcessShows() async {
        let rex = ScriptedTerminal("rex", knows: 4242)
        let finder = finder([rex])
        await finder.start(from: world([]))

        await finder.observe(patch([session(pid: nil)]))
        XCTAssertEqual(rex.asked, [], "no process yet")

        var node = session(pid: 4242)
        await finder.observe(patch([node]))
        node.facts.model = "opus"
        node.facts.terminal = rex.ref(of: 4242)
        await finder.observe(patch([node]))
        await finder.observe(patch([node]))

        XCTAssertEqual(rex.asked, [4242])
        XCTAssertEqual(fed.readings, [.terminal(TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "4242"))])
        XCTAssertEqual(fed.all.first?.provider, ProviderID("system"))
        XCTAssertEqual(fed.all.first?.subject, Self.lantern)
    }

    func test_sessionIsAskedAgainWhenItsProcessChanges() async {
        let rex = ScriptedTerminal("rex", knows: 4242, 5151)
        let finder = finder([rex])

        await finder.observe(patch([session(pid: 4242)]))
        var resumed = session(pid: 5151)
        resumed.facts.terminal = rex.ref(of: 4242)
        await finder.observe(patch([resumed]))

        XCTAssertEqual(rex.asked, [4242, 5151])
        XCTAssertEqual(fed.readings.last, .terminal(TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "5151")))
    }

    func test_firstBridgeThatKnowsTheProcessAnswers() async {
        let rex = ScriptedTerminal("rex")
        let iterm = ScriptedTerminal("iterm2", knows: 4242)
        let app = ScriptedTerminal("app", knows: 4242)
        let finder = finder([rex, iterm, app])

        await finder.observe(patch([session(pid: 4242)]))

        XCTAssertEqual(fed.readings, [.terminal(TerminalRef(bridge: "iterm2", tty: "/dev/ttys004", handle: "4242"))])
        XCTAssertEqual(app.asked, [], "a later bridge is not asked")
    }

    func test_liveSessionsOfTheStoredWorldAreAskedAtStart() async {
        let rex = ScriptedTerminal("rex", knows: 4242, 7)
        let finder = finder([rex])
        var known = session(NodeID("claude-code/session/known"), pid: 7)
        known.facts.terminal = rex.ref(of: 7)

        await finder.start(from: world([session(pid: 4242), known]))

        XCTAssertEqual(rex.asked, [7, 4242])
        XCTAssertEqual(fed.all.map(\.subject), [Self.lantern], "a terminal the World holds sends nothing")
    }

    func test_onlyALiveSessionIsAsked() async {
        let rex = ScriptedTerminal("rex", knows: 4242)
        let finder = finder([rex])
        let dormant = session(NodeID("claude-code/session/old"), pid: 4242, state: "dormant")
        let subagent = session(NodeID("claude-code/subagent/a1"), pid: 4242, kind: .subagent)
        let process = session(NodeID("system/process/4242"), pid: 4242, state: "running", kind: .process)

        await finder.start(from: world([dormant, subagent, process]))
        await finder.observe(patch([dormant, subagent, process]))

        XCTAssertEqual(rex.asked, [])
        XCTAssertTrue(fed.all.isEmpty)
    }

    func test_sessionNoBridgeKnowsKeepsNoTerminal() async {
        let rex = ScriptedTerminal("rex")
        let finder = finder([rex])

        await finder.observe(patch([session(pid: 4242)]))
        await finder.observe(patch([session(pid: 4242)]))

        XCTAssertEqual(rex.asked, [4242], "a background session is asked once, not on every change")
        XCTAssertTrue(fed.all.isEmpty)
    }

    func test_sessionWhoseNewProcessNoBridgeKnowsLosesItsTerminal() async {
        let rex = ScriptedTerminal("rex", knows: 4242)
        let finder = finder([rex])

        await finder.observe(patch([session(pid: 4242)]))
        var resumed = session(pid: 5151)
        resumed.facts.terminal = rex.ref(of: 4242)
        await finder.observe(patch([resumed]))
        resumed.facts.terminal = nil
        await finder.observe(patch([resumed]))

        XCTAssertEqual(rex.asked, [4242, 5151])
        XCTAssertEqual(fed.readings, [.terminal(rex.ref(of: 4242)), .terminal(nil)], "the old tab is cleared once")
    }

    func test_removedSessionIsAskedAgainWhenItReturns() async {
        let rex = ScriptedTerminal("rex", knows: 4242)
        let finder = finder([rex])
        await finder.observe(patch([session(pid: 4242)]))

        var removal = WorldPatch(at: day0)
        removal.removedNodes = [Self.lantern]
        await finder.observe(removal)
        await finder.observe(patch([session(pid: 4242)]))

        XCTAssertEqual(rex.asked, [4242, 4242])
    }
}

/// The finder on a real runtime with the real reducer: from a session's process to a focus on its terminal.
final class TerminalFocusFlowTests: RuntimeTestCase {
    func test_focusReachesTheTerminalTheFinderFound() async throws {
        let rex = ScriptedTerminal("rex", knows: 100)
        let background = NodeID("claude-code/session/background")
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: try journal(), scheduler: scheduler)
        parts.flushDelay = nil
        parts.terminals = [rex]
        let runtime = Runtime(parts)
        try await runtime.start()
        let finder = TerminalFinder(bridges: parts.terminals) { await runtime.feed($0) }
        let patches = runtime.patches()
        let world = await runtime.world
        let finding = Task { await finder.run(world: world, patches: patches) }
        defer { finding.cancel() }

        for event in Processes.agent(Processes.session, pid: 100) + Processes.agent(background, pid: 200) { await runtime.feed(event) }
        let found = await Processes.world(of: runtime) { $0.nodes[Processes.session]?.facts.terminal != nil && rex.asked.count == 2 }
        XCTAssertEqual(found.nodes[Processes.session]?.facts.terminal, rex.ref(of: 100))
        XCTAssertNil(found.nodes[background]?.facts.terminal)

        _ = await runtime.send(.focusTerminal(background), from: SurfaceID(raw: "window"))
        _ = await runtime.send(.focusTerminal(Processes.session), from: SurfaceID(raw: "window"))
        let focused = await rex.focused.next()
        XCTAssertEqual(focused, [TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "100")])
        XCTAssertEqual(rex.focused.all, [], "the session with no terminal focused nothing")
    }

    /// A session that ran in a terminal tab, stopped, and was resumed in the background: the tab is not its
    /// terminal any more, so Focus terminal focuses nothing.
    func test_sessionThatLosesItsTerminalClearsIt() async throws {
        let rex = ScriptedTerminal("rex", knows: 100)
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: try journal(), scheduler: scheduler)
        parts.flushDelay = nil
        parts.terminals = [rex]
        let runtime = Runtime(parts)
        try await runtime.start()
        let finder = TerminalFinder(bridges: parts.terminals) { await runtime.feed($0) }
        let patches = runtime.patches()
        let world = await runtime.world
        let finding = Task { await finder.run(world: world, patches: patches) }
        defer { finding.cancel() }
        let session = Processes.session

        for event in Processes.agent(session, pid: 100) { await runtime.feed(event) }
        let found = await Processes.world(of: runtime) { $0.nodes[session]?.facts.terminal != nil }
        XCTAssertEqual(found.nodes[session]?.facts.terminal, rex.ref(of: 100))

        await runtime.feed(Processes.event("s1/vanished", about: session, .vanished))
        await runtime.feed(Processes.event("s1/back", about: session, .appeared(NodeSeed(kind: .session, project: Processes.lantern))))
        await runtime.feed(Processes.event("s1/pid/200", about: session, .measured(.pid(200))))
        let resumed = await Processes.world(of: runtime) { $0.nodes[session]?.facts.terminal == nil }
        XCTAssertEqual(rex.asked, [100, 200], "the new process is asked about once")
        XCTAssertEqual(Processes.look(session, in: resumed), .idle, "the session runs again")
        XCTAssertEqual(resumed.nodes[session]?.facts.pid, 200)
        XCTAssertNil(resumed.nodes[session]?.facts.terminal, "no bridge knows the new process, so the old tab is cleared")

        _ = await runtime.send(.focusTerminal(session), from: SurfaceID(raw: "window"))
        await runtime.flush()
        XCTAssertEqual(rex.focused.all, [], "Focus terminal focuses nothing")
    }
}
