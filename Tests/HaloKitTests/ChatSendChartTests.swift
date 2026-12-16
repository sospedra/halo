import HaloKit
import XCTest

/// Chart 11, row for row.
final class ChatSendChartTests: XCTestCase {
    let chart = Charts.chatSend
    let sendID = EventID("i1")
    let text = "run the tests"

    func world(state: StatePath, text: String? = nil) -> World {
        var world = Kit.world(Kit.node(state: "live.idle"), Kit.node(Kit.s2, state: "live.idle", name: "pr-watch"))
        world.sends[sendID] = ChatSend(id: sendID, node: Kit.s1, hash: Chat.hash(text ?? self.text), state: state, since: Kit.t0)
        return world
    }

    func run(_ event: Event, from state: StatePath) -> (state: StatePath, effects: [Effect], world: World) {
        Kit.step(chart, sendID.raw, from: state, in: world(state: state), event)
    }

    func answer(_ result: CommandResult) -> Event {
        Kit.event(.commandEnded(.deliver(Kit.s1, text: text), result), provider: Kit.halo)
    }

    // Row 1: (none) | intent send | sending. Expand the mentions. command(deliver)
    func test_sendDeliversTheTextWithAFooterPerMention() {
        let send = Kit.intent(.send(Kit.s1, text: "ask @pr-watch", mentions: [Kit.s2]))
        let result = run(send, from: "")
        XCTAssertEqual(result.state, "sending")
        let expanded = "ask @pr-watch\n\n@pr-watch: session \(Kit.s2.raw), folder \(Kit.lantern.raw)"
        XCTAssertEqual(result.effects.commands, [.deliver(Kit.s1, text: expanded)])
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, sendID.raw, "sending")], .seconds(10))
    }

    // Row 2: sending | commandEnded(.done) | delivered
    func test_doneDelivers() {
        XCTAssertEqual(run(answer(.done), from: "sending").state, "delivered")
    }

    // Row 3: sending | commandEnded(.held) | held
    func test_heldWaitsForTheTurn() {
        XCTAssertEqual(run(answer(.held), from: "sending").state, "held")
    }

    // Row 4: held | turnStarted that carries this text | delivered
    func test_heldMessageIsDeliveredByTheTurnThatCarriesIt() {
        let carries = Kit.event(.turnStarted(TurnStart(summary: text, hash: Chat.hash(text))))
        XCTAssertEqual(run(carries, from: "held").state, "delivered")
        let other = Kit.event(.turnStarted(TurnStart(summary: "other", hash: Chat.hash("other"))))
        XCTAssertEqual(run(other, from: "held").state, "held")
    }

    // Row 5: sending | commandEnded(.refused), commandEnded(.unsupported) | refused. Show the reason
    func test_refusedOrUnsupportedShowsTheReason() {
        let refused = run(answer(.refused("socket closed")), from: "sending")
        XCTAssertEqual(refused.state, "refused")
        XCTAssertEqual(refused.world.sends[sendID]?.reason, "socket closed")
        let unsupported = run(answer(.unsupported), from: "sending")
        XCTAssertEqual(unsupported.state, "refused")
        XCTAssertEqual(unsupported.world.sends[sendID]?.reason, "unsupported")
    }

    // Row 6: sending | after 10 s | refused. Reason: no answer
    func test_silenceRefusesAfterTenSeconds() {
        let result = run(Kit.event(.timer(Kit.afterTimer(chart, sendID.raw, "sending")), at: 10, provider: Kit.halo), from: "sending")
        XCTAssertEqual(result.state, "refused")
        XCTAssertEqual(result.world.sends[sendID]?.reason, "no answer")
    }

    // Row 7: refused | intent send with the same text | sending
    func test_retryWithTheSameTextSendsAgain() {
        let retry = run(Kit.intent(.send(Kit.s1, text: text, mentions: []), id: "i2"), from: "refused")
        XCTAssertEqual(retry.state, "sending")
        XCTAssertEqual(retry.effects.commands, [.deliver(Kit.s1, text: text)])
        let other = run(Kit.intent(.send(Kit.s1, text: "something else", mentions: []), id: "i3"), from: "refused")
        XCTAssertEqual(other.state, "refused")
    }

    func test_hashIsSHA1OfTheText() {
        XCTAssertEqual(Chat.hash("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(Chat.hash(""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        XCTAssertEqual(Chat.hash(String(repeating: "a", count: 1000)), "291e9a6c66994949b57ba5e650361e98fc36b1ba")
    }
}
