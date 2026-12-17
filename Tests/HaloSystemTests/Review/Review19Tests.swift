import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Finding 19: hub.sock forwarded every intent, so a script in one session could allow another session's request.
final class Review19Tests: XCTestCase {
    private func serve(_ hub: StubHub) throws -> HubSocket {
        let folder = try temporaryFolder()
        let socket = HubSocket(hub: hub, path: folder.appending(path: "hub.sock").path)
        try socket.start()
        addTeardownBlock {
            socket.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        return socket
    }

    private func line(_ intent: Intent) throws -> String {
        String(decoding: try HaloJSON.encoder().encode(HubRequest.intent(intent, from: SurfaceID(raw: "cli"))), as: UTF8.self)
    }

    /// The halo command sends only `set`. Every other intent is refused and never reaches the hub.
    func test_review19_hubSocketRefusesEveryIntentButSet() throws {
        let world = try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: fixtures.appending(path: "worlds/busy.json")))
        let hub = StubHub(world: world)
        let socket = try serve(hub)
        let node = NodeID(raw: "claude-code/session/lantern")
        let refused: [Intent] = [
            .decide(PermissionID(raw: "perm-1"), .allow(confirmed: true)), .send(node, text: "hi", mentions: []),
            .start(ProjectID(raw: "/Users/dev/code/lantern"), prompt: "hi", name: nil), .resume(node, prompt: nil),
            .interrupt(node), .focusTerminal(node), .rename(node, "LANTERN"), .mute(.node(node), true),
        ]
        for intent in refused {
            let client = try LineClient(path: socket.path)
            try client.send(try line(intent))
            guard case .refused? = try client.reply().result else { return XCTFail("\(intent) was not refused") }
        }
        XCTAssertEqual(hub.intents.count, 0)

        let set = Intent.set(Setting(key: "general.openAtLogin", value: .bool(false)))
        let client = try LineClient(path: socket.path)
        try client.send(try line(set))
        XCTAssertEqual(try client.reply().result, .accepted)
        XCTAssertEqual(hub.intents.map(\.intent), [set])
        try client.send(#"{"op":"world"}"#)
        XCTAssertEqual(try client.reply().world, world)
        try client.send(#"{"op":"health"}"#)
        XCTAssertNotNil(try client.reply().checks)
    }
}
