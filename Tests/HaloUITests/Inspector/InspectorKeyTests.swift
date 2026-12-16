#if DEBUG
import Foundation
import HaloKit
import HaloUI
import XCTest

@MainActor
final class InspectorKeyTests: XCTestCase {
    func controller() throws -> (InspectorController, RecordingHub) {
        let hub = try RecordingHub.busy()
        return (InspectorController(hub: hub, world: hub.fixed), hub)
    }

    func test_K12_replyOpensChatWithTheComposerFocused() throws {
        let (controller, hub) = try controller()
        let webPerf = try hub.fixed.id("web-perf")
        XCTAssertTrue(controller.handle("⌘R", focused: webPerf))
        XCTAssertTrue(controller.isOpen)
        XCTAssertEqual(controller.current, webPerf)
        XCTAssertEqual(controller.tab, .chat)
        XCTAssertTrue(controller.composing)

        XCTAssertFalse(controller.handle("⌘R", focused: try hub.fixed.id("next dev")))
    }

    func test_K13_atPutsTheFocusedNodeInTheComposer() throws {
        let (controller, hub) = try controller()
        let halo = try hub.fixed.id("halo-core")
        let webPerf = try hub.fixed.id("web-perf")
        XCTAssertFalse(controller.handle("@", focused: webPerf), "@ needs the inspector open")
        controller.open(halo)
        XCTAssertTrue(controller.handle("@", focused: webPerf))
        XCTAssertEqual(controller.composer(of: halo).text, "@web-perf ")
        XCTAssertEqual(controller.composer(of: halo).sessionMentions, [webPerf])
        XCTAssertTrue(controller.composing)
        XCTAssertFalse(controller.handle("@", focused: webPerf), "the composer types its own @")
    }

    func test_K14_interruptFocusesTheTerminal() async throws {
        let (controller, hub) = try controller()
        let webPerf = try hub.fixed.id("web-perf")
        let subagent = try hub.fixed.id("bundle-scan")
        XCTAssertTrue(controller.handle("⌘.", focused: webPerf))
        XCTAssertTrue(controller.handle("⌘.", focused: subagent))
        XCTAssertFalse(controller.handle("⌘.", focused: try hub.fixed.id("linear")))
        await controller.settle()
        let owner = try XCTUnwrap(hub.fixed.nodes[subagent]?.owner)
        XCTAssertEqual(hub.intents, [.focusTerminal(webPerf), .focusTerminal(owner)])
        XCTAssertFalse(hub.intents.contains { if case .interrupt = $0 { return true } else { return false } })
    }

    func test_K17_returnOpensTheFocusedNode() throws {
        let (controller, hub) = try controller()
        let artifact = try hub.fixed.id("tech-spec.md")
        XCTAssertFalse(controller.handle("↩", focused: nil))
        XCTAssertTrue(controller.handle("↩", focused: artifact))
        XCTAssertEqual(controller.current, artifact)
        XCTAssertEqual(controller.tab, .preview)
    }

    func test_K18_commandIShowsAndHidesTheInspector() throws {
        let (controller, hub) = try controller()
        let webPerf = try hub.fixed.id("web-perf")
        XCTAssertTrue(controller.handle("⌘I", focused: nil))
        XCTAssertFalse(controller.isOpen, "nothing inspected yet")
        controller.handle("⌘I", focused: webPerf)
        XCTAssertTrue(controller.isOpen)
        controller.handle("⌘I", focused: webPerf)
        XCTAssertFalse(controller.isOpen)
        controller.handle("⌘I", focused: nil)
        XCTAssertTrue(controller.isOpen)
        XCTAssertEqual(controller.current, webPerf)
    }
}
#endif
