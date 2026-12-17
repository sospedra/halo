import HaloKit
import XCTest

/// Review finding 02, chart 8.
final class NotificationReviewTests: XCTestCase {
    /// The quit gives Claude Code its notifications back. At relaunch the restored chart still says haloOwns,
    /// and Claude Code reports that it notifies. Halo takes the notifications over again, so only one posts.
    func test_review02_relaunchTakesNotificationsBackFromTheAgent() {
        var world = ReviewKit.live()
        world.notices[Kit.claude] = "haloOwns"
        world.settings["notifications.owner"] = .text("halo")
        let quit = ReviewKit.run(world, [.lifecycle(.quitRequested), .lifecycle(.drained)], subject: ReviewKit.core, provider: Kit.halo)
        XCTAssertEqual(quit.1.commands, [.ownNotifications(false)])
        let relaunched = ReviewKit.run(quit.0, [.lifecycle(.launched), .lifecycle(.loaded)], subject: ReviewKit.core, provider: Kit.halo)
        let (after, taken) = ReviewKit.run(relaunched.0, [.agentNotifies(true)], subject: ReviewKit.core)
        XCTAssertEqual(taken.commands, [.ownNotifications(true)])
        XCTAssertEqual(after.notices[Kit.claude], "haloOwns")
    }
}
