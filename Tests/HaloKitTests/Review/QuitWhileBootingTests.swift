import HaloKit
import XCTest

/// Review finding 07: a quit before Core goes live still drains, so Claude Code gets its notifications back.
final class QuitWhileBootingTests: XCTestCase {
    let core = NodeID("halo/core")

    /// A World restored from a snapshot where Halo owns Claude Code's notifications, with Core at `state`.
    func restored(core state: StatePath) -> World {
        var world = World(at: Kit.t0)
        world.core = state
        world.notices[Kit.claude] = "haloOwns"
        world.settings["notifications.owner"] = .text("halo")
        return world
    }

    func test_review07_aQuitWhileBootingGivesNotificationsBack() {
        for state: StatePath in ["booting.loading", "booting.catchingUp"] {
            let quit = Kit.event(.lifecycle(.quitRequested), core, at: 1, provider: Kit.halo, id: "q1")

            let (world, effects) = reduce(restored(core: state), quit)

            XCTAssertEqual(world.core, "draining", state)
            XCTAssertEqual(effects.commands, [.ownNotifications(false)], state)
            let drained = reduce(world, Kit.event(.lifecycle(.drained), core, at: 2, provider: Kit.halo, id: "d1")).0
            XCTAssertEqual(drained.core, "stopped", state)
        }
    }

    func test_review07_aQuitWhileBootingDropsPendingRequests() {
        var world = restored(core: "booting.catchingUp")
        let ask = PermissionID("p1")
        world.permissions[ask] = Permission(id: ask, node: Kit.s1, call: Kit.call("t1"), risk: .low, state: "pending", since: Kit.t0)

        let (next, _) = reduce(world, Kit.event(.lifecycle(.quitRequested), core, at: 1, provider: Kit.halo, id: "q1"))

        XCTAssertNotEqual(next.permissions[ask]?.state, "pending")
    }
}
