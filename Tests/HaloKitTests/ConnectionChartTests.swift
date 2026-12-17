import HaloKit
import XCTest

/// Chart 4, row for row.
final class ConnectionChartTests: XCTestCase {
    let chart = Charts.connection
    let server = NodeID("claude-code/connection/linear@/Users/dev/code/lantern")

    func world(state: StatePath, open: Int = 0, callers: [NodeID] = []) -> World {
        var world = Kit.world(Kit.node(state: "live.working.tool"), Kit.node(Kit.s2, state: "live.idle", name: "pr-watch"))
        var node = Kit.node(server, .connection, state: state, name: "linear")
        node.inFlight = (0..<open).map { Kit.call("open\($0)", "mcp__linear__get_issue", .call, "LAN-1", server: "linear") }
        world.nodes[server] = node
        for caller in callers { world.edges[EdgeID(from: caller, to: server, kind: .uses)] = Edge(from: caller, to: server, kind: .uses, last: Kit.t0) }
        return world
    }

    func call(by caller: NodeID? = nil) -> ToolCall {
        Kit.call("t1", "mcp__linear__get_issue", .call, "LAN-204", server: "linear", by: caller)
    }

    // Row 1: (none) | toolStarted with a server | calling. uses edge from the caller
    func test_firstCallStartsCallingWithAUsesEdge() {
        let result = Kit.step(chart, server.raw, from: "", in: world(state: ""), Kit.event(.toolStarted(call())))
        XCTAssertEqual(result.state, "calling")
        XCTAssertNotNil(result.world.edges[EdgeID(from: Kit.s1, to: server, kind: .uses)])
    }

    // Row 2: ready, failing | toolStarted with this server | calling. uses edge from a new caller
    func test_newCallerReturnsToCallingWithItsOwnEdge() {
        for from in ["ready", "failing"] {
            let result = Kit.step(chart, server.raw, from: from, in: world(state: from, callers: [Kit.s1]), Kit.event(.toolStarted(call()), Kit.s2))
            XCTAssertEqual(result.state, "calling", from)
            XCTAssertNotNil(result.world.edges[EdgeID(from: Kit.s2, to: server, kind: .uses)], from)
            XCTAssertEqual(result.world.nodes[server]?.flags, [], from)
        }
    }

    // Row 3: calling | toolEnded(.ok) | ready when open calls reach 0. facts.calls + 1, edge volume + 1
    func test_okCallCountsAndReadiesWhenNoCallIsOpen() {
        let ended = Kit.event(.toolEnded(ToolCallID("t1"), .ok("done")), at: 2)
        let done = Kit.step(chart, server.raw, from: "calling", in: world(state: "calling", callers: [Kit.s1]), ended, call: call())
        XCTAssertEqual(done.state, "ready")
        XCTAssertEqual(done.world.nodes[server]?.facts.calls, 1)
        XCTAssertEqual(done.world.edges[EdgeID(from: Kit.s1, to: server, kind: .uses)]?.volume, 1)

        let open = Kit.step(chart, server.raw, from: "calling", in: world(state: "calling", open: 1, callers: [Kit.s1]), ended, call: call())
        XCTAssertEqual(open.state, "calling")
        XCTAssertEqual(open.world.nodes[server]?.facts.calls, 1)
    }

    // Row 4: calling | toolEnded(.failed) | failing when open calls reach 0. Error mark
    func test_failedCallMarksTheServer() {
        let ended = Kit.event(.toolEnded(ToolCallID("t1"), .failed("timeout")))
        let result = Kit.step(chart, server.raw, from: "calling", in: world(state: "calling"), ended, call: call())
        XCTAssertEqual(result.state, "failing")
        XCTAssertEqual(result.world.nodes[server]?.flags, [.error])
    }

    // Row 4b: calling | turnEnded, or commandEnded of a deny: the reducer let the dropped call go | ready when open calls reach 0
    func test_droppedCallReadiesWithoutCounting() {
        let deny = Decision.deny(message: nil, stop: false)
        let drops: [EventKind] = [.turnEnded(.interrupted), .commandEnded(.decide(PermissionID("claude-code/permission/p1"), deny), .done)]
        for kind in drops {
            let done = Kit.step(chart, server.raw, from: "calling", in: world(state: "calling", callers: [Kit.s1]), Kit.event(kind))
            XCTAssertEqual(done.state, "ready", kind.name)
            XCTAssertEqual(done.world.nodes[server]?.facts.calls, 0, kind.name)
            XCTAssertEqual(done.world.nodes[server]?.flags, [], kind.name)
            let open = Kit.step(chart, server.raw, from: "calling", in: world(state: "calling", open: 1, callers: [Kit.s1]), Kit.event(kind))
            XCTAssertEqual(open.state, "calling", kind.name)
        }
    }

    // Row 5: ready, failing | after 24 h with no call, or every caller ended | gone
    func test_serverIsGoneAfterADayOrWhenEveryCallerEnded() {
        for from in ["ready", "failing"] {
            let idle = Kit.event(.timer(Kit.afterTimer(chart, server.raw, from)), provider: Kit.halo)
            XCTAssertEqual(Kit.step(chart, server.raw, from: from, in: world(state: from), idle).state, "gone", from)
        }
        var callers = world(state: "ready", callers: [Kit.s1, Kit.s2])
        callers.nodes[Kit.s1]?.state = "ended"
        XCTAssertEqual(Kit.step(chart, server.raw, from: "ready", in: callers, Kit.event(.ended)).state, "ready")
        callers.nodes[Kit.s2]?.state = "ended"
        XCTAssertEqual(Kit.step(chart, server.raw, from: "ready", in: callers, Kit.event(.ended, Kit.s2)).state, "gone")
    }
}
