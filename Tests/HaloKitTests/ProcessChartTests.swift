import HaloKit
import XCTest

/// Chart 3, row for row.
final class ProcessChartTests: XCTestCase {
    let chart = Charts.process
    let pid = NodeID("system/process/41201")

    func run(_ kind: EventKind, from state: StatePath) -> (state: StatePath, effects: [Effect], node: Node?) {
        let process = Kit.node(pid, .process, state: state, owner: Kit.s1, name: "next dev")
        let result = Kit.step(chart, pid.raw, from: state, in: Kit.world(process), Kit.event(kind, pid, provider: ProviderID("system")))
        return (result.state, result.effects, result.world.nodes[pid])
    }

    // Row 1: (none) | appeared | running
    func test_R7_appearedProcessRuns() {
        let seed = NodeSeed(kind: .process, project: Kit.lantern, owner: Kit.s1)
        XCTAssertEqual(run(.appeared(seed), from: "").state, "running")
    }

    // Row 2: running | measured(.ports), not empty | listening
    func test_R7_openPortMakesItListen() {
        XCTAssertEqual(run(.measured(.ports([3000])), from: "running").state, "listening")
        XCTAssertEqual(run(.measured(.ports([])), from: "running").state, "running")
        XCTAssertEqual(run(.measured(.cost(1)), from: "running").state, "running")
    }

    // Row 3: listening | measured(.ports), empty | running
    func test_R7_closedPortsReturnToRunning() {
        XCTAssertEqual(run(.measured(.ports([])), from: "listening").state, "running")
        XCTAssertEqual(run(.measured(.ports([3000, 3001])), from: "listening").state, "listening")
    }

    // Row: running, listening | vanished | gone. A process that died while Halo was off.
    func test_R7_vanishedProcessGoes() {
        XCTAssertEqual(run(.vanished, from: "running").state, "gone")
        XCTAssertEqual(run(.vanished, from: "listening").state, "gone")
        XCTAssertEqual(run(.vanished, from: "exited.ok").state, "exited.ok")
    }

    // Row 4: running, listening | exited(0), or a status above 128 | gone. No timer
    func test_R7_cleanExitAndSignalGoAtOnce() {
        for from in ["running", "listening"] {
            for status: Int32 in [0, 129, 137, 143, 255] {
                let result = run(.exited(status: status), from: from)
                XCTAssertEqual(result.state, "gone", "\(from) \(status)")
                XCTAssertEqual(result.effects, [], "\(from) \(status)")
                XCTAssertEqual(result.node?.flags, [], "\(from) \(status)")
            }
        }
    }

    // Row 5: running, listening | exited(1...128) | exited.failed. Set facts.exit. Error mark. Timer 60 s
    func test_R7_failedExitMarksTheNode() {
        for status: Int32 in [1, 2, 127, 128] {
            let result = run(.exited(status: status), from: "listening")
            XCTAssertEqual(result.state, "exited.failed", "\(status)")
            XCTAssertEqual(result.node?.facts.exit, status)
            XCTAssertEqual(result.node?.flags, [.error])
            XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, pid.raw, "exited.failed")], .seconds(60))
            XCTAssertEqual(result.effects.notices.map(\.kind), [.processFailed])
        }
    }

    // Row 6: exited.failed | after 60 s, or its owner's next turnStarted | gone
    func test_failedExitIsGoneAfterSixtySecondsOrTheNextTurn() {
        XCTAssertEqual(run(.timer(Kit.afterTimer(chart, pid.raw, "exited.failed")), from: "exited.failed").state, "gone")
        XCTAssertEqual(run(.turnStarted(TurnStart(summary: "again")), from: "exited.failed").state, "gone")
        XCTAssertEqual(run(.exited(status: 0), from: "gone").state, "gone")
    }

    // A store from an earlier build holds nodes that wait 10 s after a clean exit. Their stored timer still ends them.
    func test_nodeOfAnEarlierBuildStillGoesOnItsStoredTimer() {
        XCTAssertEqual(run(.timer(Kit.afterTimer(chart, pid.raw, "exited.ok")), from: "exited.ok").state, "gone")
    }
}

/// Chart 3 through the reducer: when a process node leaves the World.
final class ProcessLeavingTests: XCTestCase {
    let system = ProviderID("system")
    let pid = NodeID("system/process/41201")
    var owns: EdgeID { EdgeID(from: Kit.s1, to: pid, kind: .owns) }

    /// A live World with a session and its running process, which listens when `ports` is not empty.
    func running(ports: [UInt16] = []) -> World {
        let session = NodeSeed(kind: .session, project: Kit.lantern, hints: NameHints(title: "web-perf"))
        let process = NodeSeed(kind: .process, project: Kit.lantern, owner: Kit.s1, hints: NameHints(prompt: "next dev"))
        var events = [
            Kit.event(.appeared(session), Kit.s1, at: 1, id: "s"),
            Kit.event(.appeared(process), pid, at: 2, provider: system, id: "p"),
        ]
        if !ports.isEmpty { events.append(Kit.event(.measured(.ports(ports)), pid, at: 3, provider: system, id: "ports")) }
        return events.reduce(Kit.live()) { reduce($0, $1).0 }
    }

    func exit(_ status: Int32, from world: World, at seconds: TimeInterval = 4) -> (world: World, effects: [Effect]) {
        let (next, effects) = reduce(world, Kit.event(.exited(status: status), pid, at: seconds, provider: system, id: "exit"))
        return (next, effects)
    }

    func test_endedOrKilledProcessLeavesAtOnce() throws {
        for ports: [UInt16] in [[], [3000]] {
            for status: Int32 in [0, 137, 143] {
                let before = running(ports: ports)
                XCTAssertNotNil(before.nodes[pid])
                XCTAssertNotNil(before.edges[owns])
                let (world, effects) = exit(status, from: before)
                let patch = try XCTUnwrap(effects.patches.first)

                XCTAssertNil(world.nodes[pid], "status \(status): the node stayed")
                XCTAssertNil(world.edges[owns], "status \(status): its line stayed")
                XCTAssertEqual(patch.removedNodes, [pid])
                XCTAssertEqual(patch.removedEdges, [owns])
                XCTAssertEqual(patch.nodes, [], "status \(status): the patch still names a node")
                XCTAssertEqual(effects.started, [:], "status \(status): a timer serves a node that is gone")
                XCTAssertEqual(effects.notices, [])
                XCTAssertNotNil(world.nodes[Kit.s1])
            }
        }
    }

    func test_onlyARealFailureStays() throws {
        let chart = Charts.process
        for status: Int32 in [1, 2, 127, 128] {
            let (world, effects) = exit(status, from: running())
            let node = try XCTUnwrap(world.nodes[pid], "status \(status): a real failure left")
            XCTAssertEqual(ChartLooks().look(of: node), .exitedFailed)
            XCTAssertEqual(node.flags, [.error])
            XCTAssertEqual(node.facts.exit, status)
            XCTAssertEqual(effects.started, [Kit.afterTimer(chart, pid.raw, "exited.failed"): .seconds(60)])
        }
        for status: Int32 in [0, 129, 137, 143, 255] {
            XCTAssertNil(exit(status, from: running()).world.nodes[pid], "status \(status) is no failure")
        }

        let failed = exit(1, from: running()).world
        let timer = Kit.event(.timer(Kit.afterTimer(chart, pid.raw, "exited.failed")), pid, at: 64, provider: Kit.halo, id: "t")
        let (after, effects) = reduce(failed, timer)
        XCTAssertNil(after.nodes[pid], "the failure stayed past 60 s")
        XCTAssertNil(after.edges[owns])
        XCTAssertEqual(effects.patches.first?.removedNodes, [pid])

        let turn = Kit.event(.turnStarted(TurnStart(summary: "fix it")), Kit.s1, at: 10, id: "turn")
        XCTAssertNil(reduce(failed, turn).0.nodes[pid], "a new turn of its session did not clear it")
    }

    /// A store from an earlier build: a node that waits after a clean exit, one that a signal ended, and an old
    /// failure leave when the store loads, with no timer. A failure of 20 s ago stays for the 40 s it has left.
    func test_loadDropsTheDeadProcessesOfAnEarlierBuild() {
        var world = Kit.world(Kit.node(Kit.s1, .session, state: "live.idle"))
        let states: [(String, StatePath, Int32?, TimeInterval)] = [
            ("ok", "exited.ok", nil, -5), ("killed", "exited.failed", 143, -20), ("old", "exited.failed", 1, -300),
            ("recent", "exited.failed", 1, -20), ("alive", "running", nil, -300),
        ]
        for (name, state, status, age) in states {
            var node = Kit.node(NodeID("system/process/\(name)"), .process, state: state, owner: Kit.s1, name: name)
            node.since = Kit.at(age)
            node.facts.exit = status
            world.nodes[node.id] = node
            world.edges[EdgeID(from: Kit.s1, to: node.id, kind: .owns)] = Edge(from: Kit.s1, to: node.id, kind: .owns, last: Kit.t0)
        }
        let core = NodeID("halo/core")
        world = reduce(world, Kit.event(.lifecycle(.launched), core, provider: Kit.halo, id: "l1")).0
        let (loaded, effects) = reduce(world, Kit.event(.lifecycle(.loaded), core, provider: Kit.halo, id: "l2"))

        let left = Set(loaded.nodes.values.filter { $0.kind == .process }.map(\.name))
        XCTAssertEqual(left, ["recent", "alive"])
        XCTAssertEqual(loaded.edges.count, 2)
        let timers = effects.started.filter { $0.key.chart == "process" }
        XCTAssertEqual(timers, [Kit.afterTimer(Charts.process, "system/process/recent", "exited.failed"): .seconds(40)])
        XCTAssertEqual(effects.patches.first?.removedNodes.count, 3)
    }
}
