import HaloKit
import XCTest

/// Contract change C-2 (decision 9.19): what the reducer does with tokens, cost, the transcript path and a
/// permission's input, and the looks charts 2 and 11 publish.
final class ReadingTests: XCTestCase {
    func world() -> World {
        Kit.world(Kit.node(state: "live.idle"))
    }

    func apply(_ kinds: [EventKind], to world: World) -> World {
        kinds.enumerated().reduce(world) { world, step in
            reduce(world, Kit.event(step.element, at: Double(step.offset), id: "e\(step.offset)")).0
        }
    }

    func test_tokensAccumulateAcrossMessages() {
        let first = TokenCount(input: 10, output: 5, cacheRead: 100, cacheWrite: 20)
        let second = TokenCount(input: 3, output: 2, cacheRead: 50, cacheWrite: 0)
        let after = apply([.measured(.tokens(first)), .measured(.tokens(second))], to: world())
        XCTAssertEqual(after.nodes[Kit.s1]?.facts.tokens, TokenCount(input: 13, output: 7, cacheRead: 150, cacheWrite: 20))
    }

    func test_estimatedCostAddsUntilRealCostArrives() {
        let estimated = apply([.measured(.estimatedCost(0.10)), .measured(.estimatedCost(0.05))], to: world())
        XCTAssertEqual(estimated.nodes[Kit.s1]?.facts.cost, Decimal(string: "0.15"))
        XCTAssertEqual(estimated.nodes[Kit.s1]?.facts.costIsEstimate, true)
        let real = apply([.measured(.cost(1)), .measured(.estimatedCost(0.20))], to: estimated)
        XCTAssertEqual(real.nodes[Kit.s1]?.facts.cost, 1)
        XCTAssertEqual(real.nodes[Kit.s1]?.facts.costIsEstimate, false)
        let replaced = apply([.measured(.cost(Decimal(string: "1.5")!))], to: real)
        XCTAssertEqual(replaced.nodes[Kit.s1]?.facts.cost, Decimal(string: "1.5"))
    }

    func test_transcriptReadingFillsTheTranscriptPath() {
        let path = "/Users/dev/.claude/projects/-Users-dev-code-lantern/s1.jsonl"
        let after = apply([.measured(.transcript(path))], to: world())
        XCTAssertEqual(after.nodes[Kit.s1]?.facts.transcript, path)
    }

    func test_permissionKeepsItsInput() {
        let input = #"{"command":"rm -rf build","description":"Remove the build folder"}"#
        let request = PermissionRequest(id: PermissionID("p1"), call: Kit.call("toolu_1"), input: input)
        let working = apply([.turnStarted(TurnStart(summary: "clean"))], to: world())
        let after = apply([.blocked(.permission(request))], to: working)
        XCTAssertEqual(after.permissions[PermissionID("p1")]?.input, input)
    }

    func test_chartLooksPublishPermissionAndSendLooks() {
        let looks = ChartLooks()
        let ask = { (state: StatePath) in
            Permission(id: PermissionID("p1"), node: Kit.s1, call: Kit.call("toolu_1"), risk: .low, state: state, since: Kit.t0)
        }
        XCTAssertEqual(looks.look(of: ask("pending")), .pending)
        XCTAssertEqual(looks.look(of: ask("answeredElsewhere")), .answeredElsewhere)
        XCTAssertEqual(looks.look(of: ask("dropped")), .dropped)
        let send = { (state: StatePath) in ChatSend(id: EventID("i1"), node: Kit.s1, hash: "h", state: state, since: Kit.t0) }
        XCTAssertEqual(looks.look(of: send("held")), .held)
        XCTAssertEqual(looks.look(of: send("refused")), .refused)
        XCTAssertEqual(looks.look(of: send("delivered")), .delivered)
    }
}
