import HaloKit
import XCTest

/// Chart 8, row for row.
final class NotificationOwnershipChartTests: XCTestCase {
    let chart = Charts.notificationOwnership

    func world(choice: String?) -> World {
        var world = World(at: Kit.t0)
        if let choice { world.settings["notifications.owner"] = .text(choice) }
        return world
    }

    func run(_ event: Event, from state: StatePath, choice: String? = nil, core: StatePath = "live")
        -> (state: StatePath, effects: [Effect]) {
        var world = world(choice: choice)
        world.core = core
        let result = Kit.step(chart, Kit.claude.raw, from: state, in: world, event)
        return (result.state, result.effects)
    }

    func notifies(_ on: Bool) -> Event { Kit.event(.agentNotifies(on), NodeID("halo/core")) }

    func choose(_ owner: String) -> Event { Kit.intent(.set(Setting(key: "notifications.owner", value: .text(owner)))) }

    // Row 1: unknown | agentNotifies(false) | haloOwns
    func test_R4_silentAgentLetsHaloOwnNotifications() {
        XCTAssertEqual(run(notifies(false), from: "unknown").state, "haloOwns")
    }

    // Row 2: unknown, haloOwns | agentNotifies(true), choice is ask or agent | agentOwns
    func test_R4_notifyingAgentKeepsItsNotifications() {
        for (from, choice) in [("unknown", nil), ("unknown", "agent"), ("haloOwns", "ask")] {
            let result = run(notifies(true), from: from, choice: choice)
            XCTAssertEqual(result.state, "agentOwns", from)
            XCTAssertEqual(result.effects.commands, [], from)
        }
    }

    // Row 3: unknown, agentOwns, haloOwns | agentNotifies(true), choice is halo | same. command(ownNotifications(true))
    func test_R4_haloChoiceTakesNotificationsOver() {
        for from in ["unknown", "agentOwns", "haloOwns"] {
            let result = run(notifies(true), from: from, choice: "halo")
            XCTAssertEqual(result.state, from)
            XCTAssertEqual(result.effects.commands, [.ownNotifications(true)])
        }
    }

    // Row 4: agentOwns | intent set(notifications.owner = halo) | agentOwns. command(ownNotifications(true))
    func test_R4_choosingHaloAsksTheAgentToStop() {
        let result = run(choose("halo"), from: "agentOwns", choice: "halo")
        XCTAssertEqual(result.state, "agentOwns")
        XCTAssertEqual(result.effects.commands, [.ownNotifications(true)])
    }

    // Row 5: agentOwns | agentNotifies(false) | haloOwns
    func test_R4_agentTurnedOffHandsOverToHalo() {
        XCTAssertEqual(run(notifies(false), from: "agentOwns", choice: "halo").state, "haloOwns")
    }

    // Row 6: haloOwns | intent set(notifications.owner = agent) | haloOwns. command(ownNotifications(false))
    func test_R4_choosingTheAgentGivesNotificationsBack() {
        let result = run(choose("agent"), from: "haloOwns", choice: "agent")
        XCTAssertEqual(result.state, "haloOwns")
        XCTAssertEqual(result.effects.commands, [.ownNotifications(false)])
    }

    // Row 7: haloOwns | Core enters draining, choice is halo | haloOwns. command(ownNotifications(false))
    func test_R4_quitGivesNotificationsBackWhileHaloIsClosed() {
        let quit = Kit.event(.lifecycle(.quitRequested), provider: Kit.halo)
        XCTAssertEqual(run(quit, from: "haloOwns", choice: "halo", core: "draining").effects.commands, [.ownNotifications(false)])
        XCTAssertEqual(run(quit, from: "haloOwns", choice: "ask", core: "draining").effects.commands, [])
    }
}
