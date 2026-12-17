import HaloKit
import XCTest

/// Review finding 12, chart 1.
final class SessionReviewTests: XCTestCase {
    /// `/exit` during an async subagent: the session turns dormant, and the subagent, which ran in that
    /// process, ends with it.
    func test_review12_vanishedSessionEndsItsSubagents() {
        let subagent = Kit.node(Kit.sub, .subagent, state: "live.working.thinking", owner: Kit.s1, name: "explorer")
        let (world, _) = ReviewKit.run(ReviewKit.live(Kit.node(state: "live.idle"), subagent), [.vanished])
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "dormant")
        XCTAssertEqual(world.nodes[Kit.sub]?.state, "ended")
    }
}
