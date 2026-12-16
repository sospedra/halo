#if DEBUG
import Foundation
import HaloKit
import HaloUI
import XCTest

@MainActor
final class ComposerTests: XCTestCase {
    func test_R6_mentionInsertsReferenceAndFooter() async throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let webPerf = try world.id("web-perf")
        let halo = try world.id("halo-core")
        let controller = InspectorController(hub: hub, world: world)
        controller.reply(halo)

        controller.edit("Ask @web")
        let rows = controller.composer(of: halo).candidates(in: world)
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(first.node, webPerf)
        XCTAssertEqual(first.name, "web-perf")
        XCTAssertEqual(first.project, "lantern")
        XCTAssertEqual(first.look, .thinking)

        controller.pick(first)
        controller.edit(controller.composer(of: halo).text + "about the gauge")
        XCTAssertEqual(controller.composer(of: halo).text, "Ask @web-perf about the gauge")
        let footer = controller.composer(of: halo).footer(in: world)
        XCTAssertEqual(footer, ["@web-perf: session \(webPerf.raw), folder /Users/dev/code/lantern"])

        controller.send()
        await controller.settle()
        XCTAssertEqual(hub.intents, [.send(halo, text: "Ask @web-perf about the gauge", mentions: [webPerf])])
        XCTAssertEqual(controller.composer(of: halo).text, "")
        let expanded = Chat.expand("Ask @web-perf about the gauge", mentions: [webPerf], in: world)
        XCTAssertTrue(expanded.hasSuffix("\n\n" + footer[0]))
    }

    func test_R6_nameWithSpacesUsesTheQuotedMention() throws {
        var world = try PreviewHub.fixture("busy").fixed
        let id = try world.id("migrations")
        world.nodes[id]?.name = "run migrations"
        var composer = Composer()
        composer.edit("@run")
        let row = try XCTUnwrap(composer.candidates(in: world).first)
        composer.pick(row)
        XCTAssertEqual(composer.text, "@\"run migrations\" ")
        XCTAssertEqual(composer.sessionMentions, [id])
    }

    func test_R6_artifactInsertsItsPathWithNoFooter() throws {
        let world = try PreviewHub.fixture("busy").fixed
        var composer = Composer()
        composer.edit("Read @tech")
        let row = try XCTUnwrap(composer.candidates(in: world).first)
        XCTAssertEqual(row.kind, .artifact)
        composer.pick(row)
        XCTAssertEqual(composer.text, "Read /Users/dev/code/halo/docs/tech-spec.md ")
        XCTAssertEqual(composer.sessionMentions, [])
        XCTAssertEqual(composer.footer(in: world), [])
    }

    func test_R6_deletedReferenceLosesItsFooter() throws {
        let world = try PreviewHub.fixture("busy").fixed
        var composer = Composer()
        composer.reference(try world.id("web-perf"), in: world)
        XCTAssertEqual(composer.footer(in: world).count, 1)
        composer.edit("no reference left")
        XCTAssertEqual(composer.footer(in: world), [])
        XCTAssertNil(composer.query)
    }

    func test_R6_slashCommandShowsTheFocusTerminalHint() {
        var composer = Composer()
        composer.edit("/compact")
        XCTAssertTrue(composer.showsSlashHint)
        composer.edit("compact it")
        XCTAssertFalse(composer.showsSlashHint)
    }

    func test_R5_dormantSessionResumesWithTheExpandedText() async throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let blog = try world.id("blog-draft")
        let webPerf = try world.id("web-perf")
        let controller = InspectorController(hub: hub, world: world)
        controller.reply(blog)
        controller.reference(webPerf)
        controller.edit(controller.composer(of: blog).text + "has the numbers")
        controller.send()
        await controller.settle()
        let prompt = Chat.expand("@web-perf has the numbers", mentions: [webPerf], in: world)
        XCTAssertEqual(hub.intents, [.resume(blog, prompt: prompt)])
    }

    func test_R5_refusedMessageShowsItsReasonAndRetries() async throws {
        let hub = try RecordingHub.busy()
        let world = hub.fixed
        let halo = try world.id("halo-core")
        let controller = InspectorController(hub: hub, world: world)
        controller.reply(halo)
        controller.edit("Run the tests again")
        controller.send()
        await controller.settle()
        let intent = Intent.send(halo, text: "Run the tests again", mentions: [])

        var send = ChatSend(id: EventID("e1"), node: halo, hash: Chat.hash("Run the tests again"), state: "refused", since: world.at)
        send.reason = "no answer"
        var patch = WorldPatch(at: world.at)
        patch.sends = [send]
        controller.apply(patch)
        XCTAssertEqual(controller.pendingSends(of: halo).map(\.reason), ["no answer"])
        XCTAssertEqual(controller.sent[send.hash]?.text, "Run the tests again")

        controller.retry(send)
        await controller.settle()
        XCTAssertEqual(hub.intents, [intent, intent])
    }
}
#endif
