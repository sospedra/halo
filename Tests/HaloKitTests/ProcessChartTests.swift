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

    // Row 4: running, listening | exited(0) | exited.ok. Timer 10 s
    func test_R7_cleanExitStartsTheTenSecondTimer() {
        for from in ["running", "listening"] {
            let result = run(.exited(status: 0), from: from)
            XCTAssertEqual(result.state, "exited.ok", from)
            XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, pid.raw, "exited.ok")], .seconds(10), from)
            XCTAssertEqual(result.node?.flags, [], from)
        }
    }

    // Row 5: running, listening | exited(not 0) | exited.failed. Set facts.exit. Error mark. Timer 10 min
    func test_R7_failedExitMarksTheNode() {
        let result = run(.exited(status: 1), from: "listening")
        XCTAssertEqual(result.state, "exited.failed")
        XCTAssertEqual(result.node?.facts.exit, 1)
        XCTAssertEqual(result.node?.flags, [.error])
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, pid.raw, "exited.failed")], .seconds(600))
        XCTAssertEqual(result.effects.notices.map(\.kind), [.processFailed])
    }

    // Row 6: exited.ok | after 10 s | gone
    func test_cleanExitIsGoneAfterTenSeconds() {
        XCTAssertEqual(run(.timer(Kit.afterTimer(chart, pid.raw, "exited.ok")), from: "exited.ok").state, "gone")
    }

    // Row 7: exited.failed | after 10 min, or its owner's next turnStarted | gone
    func test_failedExitIsGoneAfterTenMinutesOrTheNextTurn() {
        XCTAssertEqual(run(.timer(Kit.afterTimer(chart, pid.raw, "exited.failed")), from: "exited.failed").state, "gone")
        XCTAssertEqual(run(.turnStarted(TurnStart(summary: "again")), from: "exited.failed").state, "gone")
        XCTAssertEqual(run(.exited(status: 0), from: "gone").state, "gone")
    }
}
