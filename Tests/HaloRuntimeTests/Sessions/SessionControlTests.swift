import Darwin
import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// A process table in memory. A signalled process leaves it, so no test signals a real process.
final class FakeProcessTable: @unchecked Sendable {
    private let lock = NSLock()
    private var parents: [Int32: Int32]
    private var log: [(pid: Int32, signal: Int32)] = []
    let started: Date

    init(_ parents: [Int32: Int32], started: Date) {
        self.parents = parents
        self.started = started
    }

    var signals: [Int32: [Int32]] {
        lock.withLock { log.reduce(into: [:]) { $0[$1.pid, default: []].append($1.signal) } }
    }

    var running: Set<Int32> { lock.withLock { Set(parents.keys) } }

    var ender: ProcessEnder {
        ProcessEnder(probe: ProcessProbe(
            parents: { self.lock.withLock { self.parents } },
            started: { pid in self.lock.withLock { self.parents[pid] == nil ? nil : self.started } },
            signal: { pid, signal in
                self.lock.withLock {
                    self.log.append((pid, signal))
                    self.parents[pid] = nil
                }
            },
            pause: { _ in }
        ))
    }
}

/// Round 1 on the runtime: hide, end, park and the launch after a crash, on the real reducer and a real store.
final class SessionControlTests: RuntimeTestCase {
    let window = SurfaceID("window")
    let a = NodeID("claude-code/session/a")
    let b = NodeID("claude-code/session/b")
    let looks = ChartLooks()

    /// A runtime on the store of this test, as one launch of Halo. No provider, so the first scan ends at once.
    func launch(_ run: String, _ change: (inout Runtime.Parts) -> Void = { _ in }) async throws -> Runtime {
        var parts = parts(try SQLiteStore(at: file), reduce: HaloKit.reduce)
        parts.newID = Counter(prefix: "\(run)-").next
        change(&parts)
        return try await started(parts)
    }

    func session(_ id: NodeID, name: String, pid: Int32) -> [Event] {
        let seed = NodeSeed(kind: .session, project: ProjectID("/Users/dev/code/lantern"), hints: NameHints(title: name))
        return [
            event("appeared-\(name)", about: id.raw, .appeared(seed)),
            event("pid-\(name)", about: id.raw, .measured(.pid(pid))),
        ]
    }

    func process(_ pid: Int32, of owner: NodeID, name: String) -> [Event] {
        let id = NodeID("system/process/\(pid)")
        let seed = NodeSeed(kind: .process, project: ProjectID("/Users/dev/code/lantern"), owner: owner, hints: NameHints(prompt: name))
        let system = ProviderID("system")
        return [
            Event(id: EventID("appeared-\(pid)"), at: day0, provider: system, subject: id, kind: .appeared(seed)),
            Event(id: EventID("pid-\(pid)"), at: day0, provider: system, subject: id, kind: .measured(.pid(pid))),
        ]
    }

    func feed(_ runtime: Runtime, _ events: [Event]) async {
        for event in events { await runtime.feed(event) }
    }

    func look(_ id: NodeID, in runtime: Runtime) async -> NodeLook? {
        await runtime.world.nodes[id].map(looks.look(of:))
    }

    /// The answer of a command comes back on its own task. The clock here only bounds the wait.
    func wait(_ what: String, until done: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await done()) {
            guard ContinuousClock.now < deadline else { return XCTFail("never: \(what)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The nodes a surface lists: every node that is not hidden.
    func listed(_ world: World) -> Set<NodeID> {
        Set(world.nodes.keys.filter { !world.isHidden($0) })
    }

    // MARK: - Hide

    func test_hiddenSessionStaysHiddenAfterRestart() async throws {
        let server = NodeID("system/process/110")
        let first = try await launch("first")
        await feed(first, session(a, name: "web-perf", pid: 100) + session(b, name: "auth", pid: 300) + process(110, of: a, name: "next dev"))
        let before = await first.world
        XCTAssertEqual(listed(before), [a, b, server])

        let sent = await first.send(.hide(.node(a), true), from: window)
        XCTAssertEqual(sent, .accepted)
        let hidden = await first.world
        XCTAssertEqual(listed(hidden), [b], "the session and the process it owns leave the list")
        await first.stop()

        let second = try await launch("second")
        let restarted = await second.world
        XCTAssertTrue(restarted.isHidden(a))
        XCTAssertEqual(listed(restarted), [b], "still hidden after the restart")

        _ = await second.send(.hide(.node(a), false), from: window)
        let shown = await second.world
        XCTAssertEqual(listed(shown), [a, b, server], "Unhide shows it again")
        await second.stop()
    }

    // MARK: - End

    func test_endSessionStopsItsProcesses() async throws {
        // Session a is PID 100: its shell 110 runs a server 111, and its server 200 runs under launchd.
        // Session b is PID 300 with its own process 310.
        let table = FakeProcessTable([100: 50, 110: 100, 111: 110, 200: 1, 300: 50, 310: 300], started: day0.addingTimeInterval(-60))
        let runtime = try await launch("end") { parts in
            parts.endProcesses = { await table.ender.end($0) }
        }
        await feed(runtime, session(a, name: "web-perf", pid: 100) + session(b, name: "auth", pid: 300))
        await feed(runtime, process(110, of: a, name: "npm run dev") + process(200, of: a, name: "postgres") + process(310, of: b, name: "vite"))

        let sent = await runtime.send(.end(a), from: window)
        XCTAssertEqual(sent, .accepted)
        try await wait("session a rests") { await self.look(self.a, in: runtime) == .dormant }

        XCTAssertEqual(table.signals, [100: [SIGINT], 110: [SIGTERM], 111: [SIGTERM], 200: [SIGTERM]])
        XCTAssertEqual(table.running, [300, 310], "session b and its process still run")
        let other = await look(b, in: runtime)
        XCTAssertEqual(other, .idle)
        let world = await runtime.world
        XCTAssertEqual(world.parked, [:], "End session parks nothing")
        await runtime.stop()
    }

    func test_endWithNoEnderStopsNothingAndTheSessionStaysLive() async throws {
        let runtime = try await launch("replay")
        await feed(runtime, session(a, name: "web-perf", pid: 100))
        _ = await runtime.send(.end(a), from: window)
        await runtime.stop()
        let state = await look(a, in: runtime)
        XCTAssertEqual(state, .idle, "a runtime with no ender, such as a replay, refuses the end")
    }

    // MARK: - Park

    func test_quitAndEndSessionsParksThem() async throws {
        let table = FakeProcessTable([100: 50, 110: 100, 300: 50], started: day0.addingTimeInterval(-60))
        let first = try await launch("first") { parts in
            parts.endProcesses = { await table.ender.end($0) }
        }
        await feed(first, session(a, name: "web-perf", pid: 100) + session(b, name: "auth", pid: 300) + process(110, of: a, name: "npm run dev"))

        // Quit and end sessions: the dialog sends park, then Halo quits.
        _ = await first.send(.park, from: window)
        await first.stop()
        XCTAssertEqual(table.signals, [100: [SIGINT], 110: [SIGTERM], 300: [SIGINT]], "every live session and its processes end")
        XCTAssertEqual(table.running, [])

        let second = try await launch("second") { parts in
            parts.isRunning = { _ in false }
        }
        let world = await second.world
        XCTAssertEqual(world.parkedSessions, [b, a], "both wait for the launch sheet, in name order")
        for id in [a, b] {
            let state = await look(id, in: second)
            XCTAssertEqual(state, .dormant)
        }
        await second.stop()
    }

    func test_sessionsLiveBeforeACrashAreParked() async throws {
        let c = NodeID("claude-code/session/c")
        let first = try await launch("first")
        await feed(first, session(a, name: "web-perf", pid: 100) + session(b, name: "auth", pid: 300) + session(c, name: "docs", pid: 500))
        await first.feed(event("c-exits", about: c.raw, .vanished))
        // The crash: the log holds every event, and no quit ran.
        await first.flush()

        // At the next launch the process of a is gone. The process of b still runs.
        let second = try await launch("second") { parts in
            parts.isRunning = { $0.pid == 300 }
        }
        let world = await second.world
        XCTAssertEqual(world.parkedSessions, [a], "live before the crash, dead now")
        XCTAssertEqual(world.parked.count, 1, "b still runs, and c ended before the crash")
        let states = [await look(a, in: second), await look(b, in: second), await look(c, in: second)]
        XCTAssertEqual(states, [.dormant, .idle, .dormant])
        await second.stop()

        // The sheet was not answered, so the next launch still offers a.
        let third = try await launch("third") { parts in
            parts.isRunning = { $0.pid == 300 }
        }
        let later = await third.world
        XCTAssertEqual(later.parkedSessions, [a])
        await third.stop()
    }
}
