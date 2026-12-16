import HaloKit
import HaloUI
import XCTest

final class UIChartTests: XCTestCase {
    let alpha = NodeID("claude-code/session/alpha")
    let beta = NodeID("claude-code/session/beta")
    let gamma = NodeID("claude-code/session/gamma")

    /// Three nodes: beta right of alpha, gamma above alpha. Gamma needs you, so it comes first.
    var map: FocusMap {
        FocusMap(
            points: [alpha: .zero, beta: CGPoint(x: 100, y: 10), gamma: CGPoint(x: -10, y: 120)],
            order: [gamma, alpha, beta], needsYou: [gamma]
        )
    }

    func machine(_ events: UIEvent...) -> UIMachine {
        var machine = UIMachine()
        machine.update(map)
        for event in events { machine.handle(event) }
        return machine
    }

    func test_startsOnTheLiveGraphWithNothingOpen() {
        let start = UIMachine()
        XCTAssertFalse(start.isHistory)
        XCTAssertEqual(start.time, .live)
        XCTAssertEqual(start.camera, .fit)
        XCTAssertNil(start.inspected)
        XCTAssertEqual(start.focus, .none)
        XCTAssertEqual(start.overlay, .none)
    }

    func test_commandOneAndTwoSwitchViewsAndGraphReturnsTimeToLive() {
        let history = machine(.key(UIKeys.history), .scrub)
        XCTAssertTrue(history.isHistory)
        XCTAssertEqual(history.time, .paused)
        let back = machine(.key(UIKeys.history), .scrub, .key(UIKeys.graph))
        XCTAssertFalse(back.isHistory)
        XCTAssertEqual(back.time, .live)
    }

    func test_spaceInHistoryPlaysAndPausesAndCommandLReturnsToLive() {
        XCTAssertEqual(machine(.key(UIKeys.history), .scrub, .key(UIKeys.space)).time, .playing)
        XCTAssertEqual(machine(.key(UIKeys.history), .scrub, .key(UIKeys.space), .key(UIKeys.space)).time, .paused)
        XCTAssertEqual(machine(.key(UIKeys.history), .key(UIKeys.right)).time, .paused)
        XCTAssertEqual(machine(.key(UIKeys.history), .scrub, .key(UIKeys.space), .key(UIKeys.live)).time, .live)
    }

    func test_arrowsInTheGraphMoveFocusAndLeaveTimeLive() {
        let moved = machine(.click(alpha), .key(UIKeys.right))
        XCTAssertEqual(moved.time, .live)
        XCTAssertEqual(moved.focus, .node(beta))
    }

    func test_cameraPanIsFreeCommandZeroFitsAgainAndCommandLFollowsInGraphOnly() {
        XCTAssertEqual(machine(.camera).camera, .free)
        let refit = machine(.camera, .key(UIKeys.fit))
        XCTAssertEqual(refit.camera, .fit)
        XCTAssertEqual(refit.fits, UIMachine().fits + 1)
        XCTAssertEqual(machine(.key(UIKeys.live)).camera, .following)
        XCTAssertEqual(machine(.key(UIKeys.history), .camera, .key(UIKeys.live)).camera, .free)
        XCTAssertEqual(machine(.key(UIKeys.zoomIn)).camera, .free)
    }

    func test_clickOpensTheInspectorAndAnotherClickSwapsItsNode() {
        XCTAssertEqual(machine(.click(alpha)).inspected, alpha)
        XCTAssertEqual(machine(.click(alpha), .click(beta)).inspected, beta)
        XCTAssertEqual(machine(.click(alpha), .click(nil)).inspected, alpha)
    }

    func test_commandIToggleOnTheFocusedNodeAndReturnOpensIt() {
        XCTAssertEqual(machine(.key(UIKeys.next), .key(UIKeys.inspector)).inspected, gamma)
        XCTAssertNil(machine(.key(UIKeys.next), .key(UIKeys.inspector), .key(UIKeys.inspector)).inspected)
        XCTAssertEqual(machine(.key(UIKeys.next), .key(UIKeys.open)).inspected, gamma)
        XCTAssertNil(machine(.key(UIKeys.inspector)).inspected)
    }

    func test_escapeClosesOneThingPerPressInOrder() {
        var machine = machine(.click(alpha), .composer(true), .key(UIKeys.search))
        XCTAssertEqual(machine.overlay, .search)
        machine.handle(.key(UIKeys.escape))
        XCTAssertEqual(machine.overlay, .none)
        XCTAssertEqual(machine.focus, .composer)
        machine.handle(.key(UIKeys.escape))
        XCTAssertEqual(machine.focus, .node(alpha))
        XCTAssertEqual(machine.inspected, alpha)
        machine.handle(.key(UIKeys.escape))
        XCTAssertNil(machine.inspected)
        XCTAssertEqual(machine.focus, .node(alpha))
        machine.handle(.key(UIKeys.escape))
        XCTAssertEqual(machine.focus, .none)
    }

    func test_arrowsTakeTheNearestNodeInTheirDirection() {
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.up)).focus, .node(gamma))
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.right)).focus, .node(beta))
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.down)).focus, .node(alpha))
        XCTAssertEqual(machine(.key(UIKeys.left)).focus, .node(gamma))
    }

    func test_tabFollowsPriorityAndWraps() {
        XCTAssertEqual(machine(.key(UIKeys.next)).focus, .node(gamma))
        XCTAssertEqual(machine(.key(UIKeys.next), .key(UIKeys.next)).focus, .node(alpha))
        XCTAssertEqual(machine(.key(UIKeys.previous)).focus, .node(beta))
        XCTAssertEqual(machine(.click(beta), .key(UIKeys.next)).focus, .node(gamma))
    }

    func test_commandJMovesToTheNextNodeThatNeedsYou() {
        XCTAssertEqual(machine(.click(beta), .key(UIKeys.needsYou)).focus, .node(gamma))
        var calm = UIMachine()
        calm.update(FocusMap(points: map.points, order: map.order, needsYou: []))
        calm.handle(.key(UIKeys.needsYou))
        XCTAssertEqual(calm.focus, .none)
    }

    func test_oneOverlayIsOpenAtATime() {
        XCTAssertEqual(machine(.key(UIKeys.search), .key(UIKeys.filter)).overlay, .filter)
        XCTAssertEqual(machine(.key(UIKeys.search), .key(UIKeys.search)).overlay, .none)
        XCTAssertEqual(machine(.key(UIKeys.shortcuts)).overlay, .shortcuts)
    }

    func test_spaceOnAFocusedNodeOpensQuickLookInGraphOnly() {
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.space)).overlay, .quickLook)
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.space), .key(UIKeys.space)).overlay, .none)
        XCTAssertEqual(machine(.click(alpha), .key(UIKeys.history), .key(UIKeys.space)).overlay, .none)
        XCTAssertEqual(machine(.key(UIKeys.space)).overlay, .none)
    }

    func test_escapeDoesNotCloseTheOnboarding() {
        XCTAssertEqual(machine(.onboarding(3), .key(UIKeys.escape)).overlay, .onboarding(3))
        XCTAssertEqual(machine(.onboarding(3), .onboarding(4)).overlay, .onboarding(4))
        XCTAssertEqual(machine(.onboarding(3), .onboarding(nil)).overlay, .none)
        XCTAssertEqual(machine(.onboarding(3), .key(UIKeys.search)).overlay, .onboarding(3))
    }

    func test_aRemovedNodeClosesItsInspectorAndDropsItsFocus() {
        var patch = WorldPatch(at: Date(timeIntervalSince1970: 0))
        patch.removedNodes = [alpha]
        let after = machine(.click(alpha), .patch(patch))
        XCTAssertNil(after.inspected)
        XCTAssertEqual(after.focus, .none)
    }

    func test_thePanelsOwnControlsMoveTheInspectorRegion() {
        XCTAssertNil(machine(.click(alpha), .panel(nil)).inspected)
        XCTAssertEqual(machine(.click(alpha), .panel(beta)).inspected, beta)
        XCTAssertEqual(machine(.panel(gamma)).inspected, gamma)
    }

    func test_aCardClickFocusesTheCardAndEscapeReturnsToItsNode() {
        let card = PermissionID("claude-code/permission/1")
        let focused = machine(.click(alpha), .key(UIKeys.inspector), .card(card))
        XCTAssertEqual(focused.focus, .card(card))
        var back = focused
        back.handle(.key(UIKeys.escape))
        XCTAssertEqual(back.focus, .node(alpha))
    }

    func test_focusOrderPutsNeedsYouFirstThenErrorWorkingSleepingIdleDormant() {
        let start = Date(timeIntervalSince1970: 1_000)
        func node(_ name: String, _ state: StatePath, at offset: TimeInterval, flags: Set<Flag> = []) -> Node {
            Node(
                id: NodeID("claude-code/session/\(name)"), kind: .session, provider: ProviderID("claude-code"),
                project: ProjectID("halo"), name: name, state: state, since: start + offset, flags: flags
            )
        }
        var world = World(at: start + 100)
        for item in [
            node("dormant", "dormant", at: 0), node("idle", "live.idle", at: 5), node("asleep", "live.sleeping", at: 0),
            node("busy", "live.working.tool", at: 0), node("broken", "live.idle", at: 9, flags: [.error]),
            node("waiting", "live.blocked", at: 3), node("gone", "ended", at: 0), node("older", "live.idle", at: 1),
        ] { world.nodes[item.id] = item }
        let order = FocusMap.make(world, looks: ChartLooks(), points: [:]).order.map { $0.raw.split(separator: "/").last.map(String.init) }
        XCTAssertEqual(order, ["waiting", "broken", "busy", "asleep", "older", "idle", "dormant"])
    }
}
