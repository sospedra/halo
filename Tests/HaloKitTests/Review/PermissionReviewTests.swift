import HaloKit
import XCTest

/// Review finding 21, chart 2.
final class PermissionReviewTests: XCTestCase {
    /// A request the crash left pending has no held connection to answer it. The restart drops it, so the card
    /// never offers Allow, and no expiry timer starts for it again.
    func test_review21_restartDropsRequestsTheCrashLeftPending() {
        let pid = ReviewKit.pid
        var world = ReviewKit.live(Kit.node(state: "live.blocked"))
        world.permissions[pid] = Permission(id: pid, node: Kit.s1, call: Kit.call("t1"), risk: .low, state: "pending", since: Kit.t0)
        let (restarted, effects) = ReviewKit.run(world, [.lifecycle(.launched), .lifecycle(.loaded)], subject: ReviewKit.core, provider: Kit.halo)
        XCTAssertEqual(restarted.permissions[pid]?.state, "dropped")
        XCTAssertEqual(effects.started.keys.filter { $0.chart == Charts.permission.id }, [])
        XCTAssertEqual(effects.retracted, [NoticeID(pid.raw)])
    }
}
