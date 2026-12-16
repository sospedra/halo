import HaloKit
import XCTest

/// Chart 6, row for row.
final class MessageChartTests: XCTestCase {
    let chart = Charts.message
    let digest = Chat.hash("ring shader pass 1 is in")
    let line = EdgeID(from: Kit.s1, to: Kit.s2, kind: .talks)
    var instance: String { Msg.instance(line, digest) }

    func world(state: StatePath) -> World {
        var world = Kit.world(Kit.node(state: "live.working.tool"), Kit.node(Kit.s2, state: "live.idle", name: "pr-watch"))
        var edge = Edge(from: Kit.s1, to: Kit.s2, kind: .talks, last: Kit.t0, state: state)
        edge.hash = digest
        edge.note = "ring shader pass 1 is in"
        world.edges[line] = edge
        return world
    }

    func end(_ value: String) -> MessageEnd { MessageEnd(hash: value, summary: "ring shader pass 1 is in") }

    func run(_ event: Event, from state: StatePath) -> (state: StatePath, effects: [Effect], world: World) {
        Kit.step(chart, instance, from: state, in: world(state: state), event)
    }

    func timer(_ state: StatePath) -> Event { Kit.event(.timer(Kit.afterTimer(chart, instance, state)), provider: Kit.halo) }

    // Row 1: (none) | messageSent | travelling. Timer 10 s
    func test_R8_sentMessageTravels() {
        let result = run(Kit.event(.messageSent(end(digest))), from: "")
        XCTAssertEqual(result.state, "travelling")
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, instance, "travelling")], .seconds(10))
    }

    // Row 2: travelling | messageReceived with the same text hash | delivered. Edge volume + 1
    func test_R8_receivedEndWithTheSameHashDelivers() {
        let result = run(Kit.event(.messageReceived(end(digest)), Kit.s2, at: 2), from: "travelling")
        XCTAssertEqual(result.state, "delivered")
        XCTAssertEqual(result.world.edges[line]?.volume, 1)
        XCTAssertEqual(run(Kit.event(.messageReceived(end("other")), Kit.s2), from: "travelling").state, "travelling")
    }

    // Row 3: travelling | messageRefused | refused. Notify
    func test_R8_refusedMessageTurnsTheLineRedAndNotifies() throws {
        let result = run(Kit.event(.messageRefused(end(digest))), from: "travelling")
        XCTAssertEqual(result.state, "refused")
        let notice = try XCTUnwrap(result.effects.notices.first)
        XCTAssertEqual(notice.kind, .deliveryFailed)
        XCTAssertEqual(notice.node, Kit.s1)
    }

    // Row 4: travelling | after 10 s | undelivered
    func test_R8_silentMessageIsUndeliveredAfterTenSeconds() {
        let result = run(timer("travelling"), from: "travelling")
        XCTAssertEqual(result.state, "undelivered")
        XCTAssertEqual(result.effects.notices.map(\.kind), [.deliveryFailed])
    }

    // Row 5: delivered | after 10 s | steady
    func test_deliveredLineSettlesAfterTenSeconds() {
        XCTAssertEqual(run(timer("delivered"), from: "delivered").state, "steady")
    }

    // Row 6: refused, undelivered | after 10 min, or the next delivered on this edge | steady
    func test_failedLineSettlesAfterTenMinutes() {
        for from in ["refused", "undelivered"] {
            XCTAssertEqual(run(timer(from), from: from).state, "steady", from)
        }
    }
}
