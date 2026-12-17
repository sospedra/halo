import HaloKit
import XCTest

/// Review finding 09, chart 4: calls that never get toolEnded.
final class ConnectionReviewTests: XCTestCase {
    let deny = Decision.deny(message: nil, stop: false)

    func asked() -> [EventKind] {
        [
            .toolStarted(ReviewKit.serverCall()),
            .blocked(.permission(PermissionRequest(id: ReviewKit.pid, call: ReviewKit.serverCall()))),
            .intent(.decide(ReviewKit.pid, deny), from: SurfaceID("window")),
        ]
    }

    /// A call the person denies in Halo never runs. The answer that reached the agent lets it go,
    /// so its server stops calling and the session's open calls hold only what still runs.
    func test_review09_deniedServerCallLeavesItsServer() {
        let answered: [EventKind] = [.commandEnded(.decide(ReviewKit.pid, deny), .done), .unblocked]
        let (world, _) = ReviewKit.run(ReviewKit.live(Kit.node(state: "live.working.thinking")), asked() + answered)
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.state, "ready")
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.inFlight, [])
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.facts.calls, 0)
        XCTAssertEqual(world.nodes[Kit.s1]?.inFlight, [])
    }

    /// A deny the agent never got, because the terminal answered first, keeps the call: it may run.
    func test_review09_refusedDenyKeepsTheCall() {
        let refused: [EventKind] = [.commandEnded(.decide(ReviewKit.pid, deny), .refused("The request is already closed"))]
        let (world, _) = ReviewKit.run(ReviewKit.live(Kit.node(state: "live.working.thinking")), asked() + refused)
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.state, "calling")
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.inFlight.map(\.id), [ToolCallID("t1")])
    }

    /// A call stopped with Esc never gets toolEnded either. The end of the turn lets every open call go.
    func test_review09_turnEndLetsAStoppedServerCallGo() {
        let stopped: [EventKind] = [.toolStarted(ReviewKit.serverCall()), .turnEnded(.interrupted)]
        let (world, _) = ReviewKit.run(ReviewKit.live(Kit.node(state: "live.working.thinking")), stopped)
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.state, "ready")
        XCTAssertEqual(world.nodes[ReviewKit.linear]?.inFlight, [])
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.idle")
    }
}
