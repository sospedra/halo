import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// A3 and A13: every node is an element VoiceOver reads, with rotors, actions and announcements.
@MainActor final class VoiceOverTests: XCTestCase {
    /// The graph in an offscreen window, as VoiceOver finds it.
    private func graph(_ fixture: String) throws -> (scene: GraphScene, audit: ScreenAudit, root: AXItem) {
        let stage = try AuditScreens.stage(fixture)
        let audit = ScreenAudit(fixture, backdrop: stage.backdrop, content: GraphView(scene: stage.scene))
        let root = try XCTUnwrap(audit.elements.first { $0.label == "Graph" })
        return (stage.scene, audit, root)
    }

    /// The spec's example: Label: web-perf, Claude session in lantern. The value counts the readings.
    func test_A3_voiceOverReadsTheLabelOfAFixtureNode() throws {
        let world = try Scenes.world("busy")
        let node = try XCTUnwrap(world.nodes[try world.named("web-perf")])
        let speech = NodeSpeech.make(node, in: world, looks: ChartLooks())
        XCTAssertEqual(speech.label, "web-perf, Claude session in lantern")
        XCTAssertEqual(speech.value, "Thinking since \(AskText.exact(node.since)). Context 62 percent. 3 of 7 tasks. "
            + "128 lines added, 40 removed. 1 dollar 84. 2 subagents, 1 failed process.")
        XCTAssertEqual(speech.hint, "Return opens the inspector.")
        XCTAssertEqual(speech.role, "session")
    }

    /// Every node on the graph is a button element with a label, a value and a hint, in focus order.
    func test_A3_everyNodeIsAnElementWithALabelValueAndHint() throws {
        let (scene, _, root) = try graph("busy")
        let shown = scene.world.nodes.values.filter { scene.drawing(of: $0.id)?.isGone == false }
        XCTAssertEqual(root.children.count, shown.count)
        for item in root.children {
            XCTAssertEqual(item.role, "AXButton", item.summary)
            XCTAssertFalse((item.label ?? "").isEmpty, item.summary)
            XCTAssertFalse((item.value ?? "").isEmpty, item.summary)
            XCTAssertEqual(item.help, NodeSpeech.hint, item.summary)
            XCTAssertGreaterThanOrEqual(min(item.frame.width, item.frame.height), Metrics.hitArea - 0.01, item.summary)
        }
        XCTAssertEqual(root.children.first?.label, "auth-statechart, Claude session in lantern", "what needs you comes first")
    }

    /// Rotors list Needs you, Errors and Projects, and walk their nodes in order.
    func test_A3_rotorsListNeedsYouErrorsAndProjects() throws {
        let (scene, _, root) = try graph("busy")
        XCTAssertEqual(root.rotors, ["Needs you", "Errors", "Projects"])
        let rotors = scene.accessibility.rotors(of: scene)
        XCTAssertEqual(walk(rotors[0]), ["auth-statechart, Claude session in lantern"])
        XCTAssertEqual(walk(rotors[1]), ["vitest, process of web-perf"])
        XCTAssertEqual(walk(rotors[2]), ["halo", "lantern", "meridian", "sospedra.me"])
        XCTAssertEqual(walk(rotors[0], backward: true), walk(rotors[0]).reversed())
    }

    /// Every stop of a rotor from the start, as VoiceOver asks for them one by one.
    private func walk(_ rotor: NSAccessibilityCustomRotor, backward: Bool = false) -> [String] {
        var stops: [String] = []
        var current: NSAccessibilityCustomRotor.ItemResult?
        for _ in 0..<50 {
            let search = NSAccessibilityCustomRotor.SearchParameters()
            search.currentItem = current
            search.searchDirection = backward ? .previous : .next
            guard let next = rotor.itemSearchDelegate?.rotor(rotor, resultFor: search) else { break }
            stops.append(next.customLabel ?? (next.targetElement as AnyObject as? NodeElement)?.speech.label ?? "")
            current = next
        }
        return stops
    }

    /// A request that starts pending is announced once. A replay announces nothing.
    func test_A3_aNewRequestIsAnnounced() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world)
        var heard: [String] = []
        scene.accessibility.announce = { heard.append($0) }
        var permission = try XCTUnwrap(try Scenes.world("needs-you").permissions[NeedsYou.risky])
        permission.since = world.at
        var patch = WorldPatch(at: world.at.addingTimeInterval(1))
        patch.permissions = [permission]
        scene.apply(patch)
        XCTAssertEqual(heard, ["auth-statechart needs you. Wants to run a command in /Users/dev/code/lantern"])
        scene.apply(WorldPatch(at: world.at.addingTimeInterval(2)))
        XCTAssertEqual(heard.count, 1, "a request is announced once")

        let replay = Scenes.scene(World(at: world.at))
        replay.accessibility.announces = false
        replay.accessibility.announce = { heard.append($0) }
        replay.show(scene.world)
        XCTAssertEqual(heard.count, 1, "a replay announces nothing")
    }

    /// A VoiceOver walk: the Needs you rotor finds the node, its actions answer the request,
    /// and a press opens the inspector, where the card's Allow button is an element too.
    func test_A3_voiceOverWalkAnswersAPermission() throws {
        let (scene, _, _) = try graph("needs-you")
        var decided: [(PermissionID, Decision)] = []
        scene.accessibility.decide = { decided.append(($0, $1)) }
        var selected: [NodeID?] = []
        scene.onSelect = { selected.append($0) }
        let rotor = scene.accessibility.rotors(of: scene)[0]
        let first = NSAccessibilityCustomRotor.SearchParameters()
        first.searchDirection = .next
        let found = try XCTUnwrap(rotor.itemSearchDelegate?.rotor(rotor, resultFor: first))
        let element = try XCTUnwrap(found.targetElement as AnyObject as? NodeElement)
        XCTAssertEqual(element.id, NeedsYou.auth)
        let risky = try XCTUnwrap(element.accessibilityCustomActions())
        XCTAssertEqual(risky.map(\.name), ["Allow", "Deny"], "a risky request offers no Always allow")
        let perf = try XCTUnwrap(scene.accessibility.element(of: NeedsYou.perf, in: scene))
        let actions = try XCTUnwrap(perf.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Allow", "Always allow", "Deny"])
        XCTAssertTrue(try XCTUnwrap(actions.first).handler?() ?? false)
        XCTAssertEqual(decided.map(\.0), [NeedsYou.fetch])
        XCTAssertEqual(decided.map(\.1), [PermissionClicks.allow])
        XCTAssertTrue(element.accessibilityPerformPress())
        XCTAssertEqual(selected, [NeedsYou.auth])

        let world = try Scenes.world("needs-you")
        let board = AskBoard(looks: TestLooks(), world: world)
        var sent: [Intent] = []
        board.send = { sent.append($0) }
        let row = try XCTUnwrap(board.request(of: NeedsYou.auth))
        let backdrop = Backdrop(size: CGSize(width: 440, height: 400), sky: try AuditScreens.stage("needs-you").sky)
        let card = ScreenAudit("card", backdrop: backdrop, content: InspectorCard(row: row, actions: AskActions(board: board) { _ in }))
        let allow = try XCTUnwrap(card.elements.first { $0.role == "AXButton" && $0.name.hasPrefix("Allow") })
        XCTAssertTrue(allow.press())
        XCTAssertEqual(sent, [.decide(NeedsYou.risky, PermissionClicks.allow)])
    }

    /// Time on screen is relative. The value holds the exact time, so it does not change as the minutes pass.
    func test_A13_theValueHoldsTheExactTime() throws {
        let world = try Scenes.world("busy")
        let id = try world.named("web-perf")
        let node = try XCTUnwrap(world.nodes[id])
        let scene = Scenes.scene(world)
        let element = try XCTUnwrap(scene.accessibility.element(of: id, in: scene))
        XCTAssertEqual(scene.drawing(of: id)?.captions.first?.text, "Thinking · 4m")
        let value = try XCTUnwrap(element.accessibilityValue() as? String)
        XCTAssertTrue(value.hasPrefix("Thinking since \(AskText.exact(node.since))."), value)
        XCTAssertFalse(value.contains("4m"))
        scene.wallClock = { Date(timeIntervalSinceReferenceDate: 600) }
        scene.apply(WorldPatch(at: world.at.addingTimeInterval(600)))
        XCTAssertEqual(scene.drawing(of: id)?.captions.first?.text, "Thinking · 14m")
        XCTAssertEqual(scene.accessibility.element(of: id, in: scene)?.accessibilityValue() as? String, value)
    }
}
