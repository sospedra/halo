import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// The runtime path from a sighting to the events of chart 3, on a tracker the test drives.
final class ProcessFeedTests: ProcessFeedTestCase {
    let tracker = ScriptedTracker()
    let session = Processes.session

    /// The session's claude process is 100. A Bash call's shell, 200, starts npm, 300, which starts next, 400.
    @discardableResult
    func startBashJob() async throws -> World {
        try await start(owner: SessionOwner(pids: [100: session]), tracker: tracker)
        await feed(Processes.agent(session, pid: 100))
        let script = "source ~/.snapshot.sh 2>/dev/null || true && eval 'npm run dev' < /dev/null && pwd -P >| /tmp/cwd"
        var shell = Processes.new(200, parent: 100, ["/bin/zsh", "-c", script])
        shell.folder = "/Users/dev/code/lantern"
        tracker.send(
            Processes.new(100, parent: 50, ["claude"]),
            shell,
            Processes.new(300, parent: 200, ["node", "/usr/local/bin/npm", "run", "dev"]),
            Processes.new(400, parent: 300, ["node", "/Users/dev/code/lantern/node_modules/.bin/next", "dev"]),
            Processes.change(400, .ports([3000]))
        )
        return await Processes.world(of: runtime) { $0.nodes[Processes.node(200)]?.facts.ports == [3000] }
    }

    func test_R7_shellOfABashCallIsANodeAndItsChildrenFoldIntoIt() async throws {
        let world = try await startBashJob()
        let shell = try XCTUnwrap(world.nodes[Processes.node(200)])
        XCTAssertEqual(shell.kind, .process)
        XCTAssertEqual(shell.owner, session)
        XCTAssertEqual(shell.name, "npm run dev")
        XCTAssertEqual(shell.facts.pid, 200)
        XCTAssertEqual(shell.facts.folder, "/Users/dev/code/lantern")
        XCTAssertEqual(Processes.look(shell.id, in: world), .listening)
        XCTAssertNotNil(world.edges[EdgeID(from: session, to: shell.id, kind: .owns)])
        let processes = world.nodes.values.filter { $0.kind == .process }.map(\.id)
        XCTAssertEqual(processes, [shell.id], "the agent and the folded children made nodes")
    }

    /// Chart 3 gap: after a relaunch, a live process node whose PID is gone gets vanished and goes.
    /// One whose PID still runs stays, and the tracker reports it again.
    func test_R7_relaunchEndsProcessesWhosePIDIsGone() async throws {
        try await startBashJob()
        let asked = AskedPIDs()
        relaunch(alive: { asked.note($0) })
        let kept = await Processes.world(of: runtime) { _ in asked.contains(200) }
        XCTAssertEqual(Processes.look(Processes.node(200), in: kept), .listening)
        relaunch(alive: { $0 != 200 })
        let swept = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)] == nil }
        XCTAssertNil(swept.nodes[Processes.node(200)])
    }

    /// A new feed with no sightings, as after a relaunch of the app, with the liveness check the test gives.
    func relaunch(alive: @escaping @Sendable (Int32) -> Bool) {
        feed?.cancel()
        let feeding = ProcessFeed(runtime: runtime, tracker: ScriptedTracker(), alive: alive)
        feed = Task { await feeding.run() }
    }

    /// A daemonized job outlives its shell. It becomes a node of its own and keeps its port. The shell ended well, so it leaves.
    func test_R7_foldedJobBecomesItsOwnNodeWhenItsShellExits() async throws {
        try await startBashJob()
        tracker.send(Processes.change(200, .exited(status: 0)))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(300)]?.facts.ports == [3000] }

        XCTAssertNil(world.nodes[Processes.node(200)])
        let job = try XCTUnwrap(world.nodes[Processes.node(300)])
        XCTAssertEqual(job.name, "npm run dev")
        XCTAssertEqual(job.owner, session)
        XCTAssertEqual(Processes.look(job.id, in: world), .listening)
        XCTAssertNil(world.nodes[Processes.node(400)])
    }

    func test_R7_portsCloseAndAFailedExitMarksTheNode() async throws {
        try await startBashJob()
        tracker.send(Processes.change(400, .ports([])))
        let closed = await Processes.world(of: runtime) { Processes.look(Processes.node(200), in: $0) == .running }
        XCTAssertEqual(closed.nodes[Processes.node(200)]?.facts.ports, [])
        tracker.send(Processes.change(400, .exited(status: 0)), Processes.change(300, .exited(status: 0)), Processes.change(200, .exited(status: 1)))
        let failed = await Processes.world(of: runtime) { Processes.look(Processes.node(200), in: $0) == .exitedFailed }

        let shell = try XCTUnwrap(failed.nodes[Processes.node(200)])
        XCTAssertEqual(Processes.look(shell.id, in: failed), .exitedFailed)
        XCTAssertEqual(shell.facts.exit, 1)
        XCTAssertEqual(shell.flags, [.error])
    }

    /// The tracker can see a process before the provider's events about its session reach the World.
    func test_R7_processWaitsForItsSessionAndItsSessionPID() async throws {
        try await start(owner: SessionOwner(pids: [100: session]), tracker: tracker)
        tracker.send(Processes.new(100, parent: 50, ["claude"]), Processes.new(200, parent: 100, ["/bin/zsh", "-c", "swift build"]))
        await feed(Processes.agent(session))
        let early = await Processes.world(of: runtime, within: .milliseconds(200)) { $0.nodes.values.contains { $0.kind == .process } }
        XCTAssertFalse(early.nodes.values.contains { $0.kind == .process }, "a process was decided before its session PID was known")

        await feed(Processes.agent(session, pid: 100))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)] != nil }
        XCTAssertEqual(world.nodes[Processes.node(200)]?.name, "swift build")
        XCTAssertNil(world.nodes[Processes.node(100)], "the session's own process made a node")
    }

    /// § Process ownership 7: a subagent's Bash call makes a node of the subagent.
    func test_R7_processOfASubagentBelongsToTheSubagent() async throws {
        let subagent = Processes.subagent
        try await start(owner: SessionOwner(pids: [100: session, 200: subagent]), tracker: tracker)
        await feed(Processes.agent(session, pid: 100) + Processes.subagent(subagent, of: session))
        tracker.send(Processes.new(100, parent: 50, ["claude"]), Processes.new(200, parent: 100, ["/bin/zsh", "-c", "eval 'pnpm test'"]))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)] != nil }

        XCTAssertEqual(world.nodes[Processes.node(200)]?.owner, subagent)
        XCTAssertEqual(world.nodes[Processes.node(200)]?.name, "pnpm test")
        XCTAssertNotNil(world.edges[EdgeID(from: subagent, to: Processes.node(200), kind: .owns)])
    }

    /// A Bash call starts another claude, which is a session of its own. It is that session's agent, not a job of the
    /// first session, even when its PID reaches the World after the tracker saw it.
    func test_R7_claudeStartedByABashCallIsTheAgentOfItsOwnSession() async throws {
        let other = NodeID("claude-code/session/s2")
        try await start(owner: SessionOwner(pids: [100: session, 300: other]), tracker: tracker)
        await feed(Processes.agent(session, pid: 100) + Processes.agent(other))
        tracker.send(
            Processes.new(100, parent: 50, ["claude"]),
            Processes.new(200, parent: 100, ["/bin/zsh", "-c", "eval 'claude -p review'"]),
            Processes.new(300, parent: 200, ["claude", "-p", "review"])
        )
        await Processes.world(of: runtime) { $0.nodes[Processes.node(200)] != nil }
        await feed(Processes.agent(other, pid: 300))
        tracker.send(Processes.new(400, parent: 300, ["/bin/zsh", "-c", "eval 'npm test'"]), Processes.change(400, .ports([9229])))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(400)]?.facts.ports == [9229] }

        XCTAssertNil(world.nodes[Processes.node(300)], "the second session's claude made a node")
        XCTAssertEqual(world.nodes[Processes.node(400)]?.owner, other)
        XCTAssertEqual(world.nodes[Processes.node(200)]?.owner, session)
        XCTAssertEqual(world.nodes[Processes.node(200)]?.facts.ports, [])
    }

    /// A PID comes back for another process while the node of the first one still shows its failure.
    func test_R7_reusedPIDTakesANewNode() async throws {
        try await startBashJob()
        tracker.send(Processes.change(200, .exited(status: 1)), Processes.new(200, parent: 100, ["/bin/zsh", "-c", "eval 'git status'"]))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(200, suffix: "-2")] != nil }

        XCTAssertEqual(world.nodes[Processes.node(200, suffix: "-2")]?.name, "git status")
        XCTAssertEqual(Processes.look(Processes.node(200), in: world), .exitedFailed)
    }

    /// The tracker shows a process only once it has lived 2 s. A shell that daemonized a server and exited before
    /// that is never shown: the server comes under the shell's PID, then the shell's exit follows.
    /// The server is a node of its session, and the shell leaves no node and no event.
    func test_R7_orphanOfAParentTheTrackerNeverShowedBecomesANode() async throws {
        try await start(owner: SessionOwner(pids: [100: session, 300: session]), tracker: tracker)
        await feed(Processes.agent(session, pid: 100))
        tracker.send(
            Processes.new(100, parent: 50, ["claude"]),
            Processes.new(300, parent: 200, ["node", "/Users/dev/code/lantern/server.js"]),
            Processes.change(200, .exited(status: 0)),
            Processes.change(300, .ports([8080]))
        )
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(300)]?.facts.ports == [8080] }

        XCTAssertEqual(world.nodes[Processes.node(300)]?.owner, session)
        XCTAssertEqual(Processes.look(Processes.node(300), in: world), .listening)
        XCTAssertNil(world.nodes[Processes.node(200)])
        await runtime.flush()
        let stored = try await runtime.parts.journal.events(after: nil, limit: .max)
        XCTAssertEqual(stored.filter { $0.subject == Processes.node(200) }, [])
    }

    /// After a relaunch the tracker reports every process again. A running node stays the same node.
    func test_R7_relaunchedFeedKeepsTheNodeOfARunningProcess() async throws {
        try await startBashJob()
        let again = ScriptedTracker()
        restart(on: again)
        again.send(
            Processes.new(100, parent: 50, ["claude"]),
            Processes.new(200, parent: 100, ["/bin/zsh", "-c", "eval 'npm run dev'"]),
            Processes.new(300, parent: 200, ["node", "/usr/local/bin/npm", "run", "dev"]),
            Processes.change(300, .ports([3000, 3001]))
        )
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)]?.facts.ports == [3000, 3001] }

        XCTAssertEqual(world.nodes[Processes.node(200)]?.facts.ports, [3000, 3001])
        XCTAssertEqual(world.nodes.values.filter { $0.kind == .process }.count, 1)
    }

    /// An exec keeps the PID and the node, and the node takes the new command's name.
    func test_R7_execRenamesTheNode() async throws {
        try await start(owner: SessionOwner(pids: [100: session, 200: session]), tracker: tracker)
        await feed(Processes.agent(session, pid: 100))
        tracker.send(Processes.new(100, parent: 50, ["claude"]), Processes.new(200, parent: 1, ["/bin/sh", "/Users/dev/code/lantern/start.sh"]))
        let before = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)] != nil }
        XCTAssertEqual(before.nodes[Processes.node(200)]?.name, "sh")
        tracker.send(Processes.new(200, parent: 1, ["node", "/Users/dev/code/lantern/node_modules/.bin/vite", "--port", "5173"]))
        let world = await Processes.world(of: runtime) { $0.nodes[Processes.node(200)]?.name == "vite" }
        XCTAssertEqual(world.nodes[Processes.node(200)]?.name, "vite")
    }

    func test_R7_processNamesReadLikeTheCommand() async throws {
        let commands: [(arguments: [String], name: String)] = [
            (["node", "/Users/dev/code/lantern/node_modules/.bin/next", "dev"], "next dev"),
            (["/bin/zsh", "-c", "cd web && npm run dev | tee dev.log"], "npm run dev"),
            (["/bin/sh", "-c", "nohup PORT=8080 python3 -m http.server > /dev/null 2>&1 &"], "python3"),
            (["/usr/bin/swift", "build", "-c", "release"], "swift build"),
            (["node", "/Users/dev/code/lantern/node_modules/vitest/vitest.mjs", "run"], "vitest run"),
            (["/bin/bash", "-c", "sleep 0.4; exit 3"], "sleep"),
            ([], "nc"),
        ]
        let pids = (0..<Int32(commands.count)).map { 700 + $0 }
        try await start(owner: SessionOwner(pids: Dictionary(uniqueKeysWithValues: pids.map { ($0, session) })), tracker: tracker)
        await feed(Processes.agent(session, pid: 100))
        for (pid, command) in zip(pids, commands) {
            var sighting = Processes.new(pid, parent: 1, command.arguments)
            sighting.command = command.arguments.isEmpty ? "nc" : sighting.command
            tracker.send(sighting)
        }
        let world = await Processes.world(of: runtime) { world in pids.allSatisfy { world.nodes[Processes.node($0)] != nil } }
        XCTAssertEqual(pids.map { world.nodes[Processes.node($0)]?.name ?? "" }, commands.map(\.name))
    }
}

/// The PIDs a liveness check was asked about. Each one counts as alive.
final class AskedPIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var pids: Set<Int32> = []

    func note(_ pid: Int32) -> Bool {
        lock.withLock { _ = pids.insert(pid) }
        return true
    }

    func contains(_ pid: Int32) -> Bool {
        lock.withLock { pids.contains(pid) }
    }
}
