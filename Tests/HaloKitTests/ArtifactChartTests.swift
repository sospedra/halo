import HaloKit
import XCTest

/// Chart 5, row for row.
final class ArtifactChartTests: XCTestCase {
    let chart = Charts.artifact
    let path = "/Users/dev/code/lantern/docs/plan.md"
    var doc: NodeID { NodeID("claude-code/artifact/\(path)") }

    func world(state: StatePath) -> World {
        var world = Kit.world(Kit.node(state: "live.working.tool"), Kit.node(Kit.s2, state: "live.working.tool", name: "pr-watch"))
        world.nodes[doc] = Kit.node(doc, .artifact, state: state, owner: Kit.s1, name: "plan.md")
        return world
    }

    func ended(_ verb: ToolVerb, by subject: NodeID = Kit.s1, at seconds: TimeInterval = 0) -> (Event, ToolCall) {
        let call = Kit.call("t1", verb == .write ? "Write" : "Read", verb, "docs/plan.md", paths: [path])
        return (Kit.event(.toolEnded(ToolCallID("t1"), .ok("done")), subject, at: seconds), call)
    }

    func run(_ verb: ToolVerb, by subject: NodeID = Kit.s1, from state: StatePath, at seconds: TimeInterval = 0)
        -> (state: StatePath, effects: [Effect], world: World) {
        let (event, call) = ended(verb, by: subject, at: seconds)
        return Kit.step(chart, doc.raw, from: state, in: world(state: state), event, call: call)
    }

    // Row 1: (none) | toolEnded(.ok), verb write, path passes the filter | fresh. owns edge from the writer
    func test_writtenDocumentIsFreshWithAnOwnsEdge() {
        let result = run(.write, from: "")
        XCTAssertEqual(result.state, "fresh")
        XCTAssertEqual(result.world.edges[EdgeID(from: Kit.s1, to: doc, kind: .owns)]?.volume, 1)
        XCTAssertEqual(result.effects.started[Kit.afterTimer(chart, doc.raw, "fresh")], .seconds(600))
    }

    // Row 2: fresh | after 10 min | settled
    func test_freshSettlesAfterTenMinutes() {
        let timer = Kit.event(.timer(Kit.afterTimer(chart, doc.raw, "fresh")), doc, provider: Kit.halo)
        XCTAssertEqual(Kit.step(chart, doc.raw, from: "fresh", in: world(state: "fresh"), timer).state, "settled")
    }

    // Row 3: fresh, settled | another write to the path | fresh. Update facts.lines. Edge volume + 1
    func test_anotherWriteMakesItFreshAgainAndAddsItsLines() {
        for from in ["fresh", "settled"] {
            var world = world(state: from)
            world.nodes[doc]?.facts.lines = LineChange(added: 10, removed: 2)
            var call = Kit.call("t1", "Edit", .write, "docs/plan.md", paths: [path])
            call.lines = LineChange(added: 5, removed: 1)
            let event = Kit.event(.toolEnded(ToolCallID("t1"), .ok("done")), at: 60)
            let result = Kit.step(chart, doc.raw, from: from, in: world, event, call: call)
            XCTAssertEqual(result.state, "fresh", from)
            XCTAssertEqual(result.world.nodes[doc]?.facts.lines, LineChange(added: 15, removed: 3), from)
            XCTAssertEqual(result.world.edges[EdgeID(from: Kit.s1, to: doc, kind: .owns)]?.volume, 1, from)
        }
    }

    // Row 4: fresh, settled | toolEnded(.ok), verb read, by another session | same. uses edge from the reader
    func test_readByAnotherSessionAddsAUsesEdge() {
        for from in ["fresh", "settled"] {
            let result = run(.read, by: Kit.s2, from: from)
            XCTAssertEqual(result.state, from)
            XCTAssertNotNil(result.world.edges[EdgeID(from: Kit.s2, to: doc, kind: .uses)], from)
        }
        let own = run(.read, by: Kit.s1, from: "fresh")
        XCTAssertNil(own.world.edges[EdgeID(from: Kit.s1, to: doc, kind: .uses)])
    }

    // Row 5: fresh, settled | the file is missing when selected or at the hourly sweep | missing
    func test_missingFileDims() {
        for from in ["fresh", "settled"] {
            let missing = Kit.event(.vanished, doc, provider: Kit.halo)
            XCTAssertEqual(Kit.step(chart, doc.raw, from: from, in: world(state: from), missing).state, "missing", from)
        }
    }

    // Row 6: settled, missing | after 24 h with no write or read | gone
    func test_untouchedArtifactIsGoneAfterADay() {
        for from in ["settled", "missing"] {
            let timer = Kit.event(.timer(Kit.afterTimer(chart, doc.raw, from)), doc, provider: Kit.halo)
            let result = Kit.step(chart, doc.raw, from: from, in: world(state: from), timer)
            XCTAssertEqual(result.state, "gone", from)
        }
        let read = run(.read, by: Kit.s2, from: "settled")
        XCTAssertEqual(read.effects.started[Kit.afterTimer(chart, doc.raw, "settled")], .seconds(86400))
    }
}
