#if DEBUG
import HaloKit
import HaloUI
import XCTest

final class PreviewHubTests: XCTestCase {
    func test_previewHubDecodesBusyWorld() async throws {
        let world = try await PreviewHub.fixture("busy").world()
        let sessions = world.nodes.values.filter { $0.kind == .session }
        XCTAssertEqual(
            Set(sessions.map(\.name)),
            ["web-perf", "auth-statechart", "inbox-digest", "pr-watch", "wishlist-sync", "migrations", "halo-core", "spritekit", "blog-draft"]
        )
        XCTAssertEqual(sessions.filter { $0.state == "dormant" }.map(\.name), ["blog-draft"])
        XCTAssertEqual(world.nodes.values.filter { $0.kind == .artifact }.map(\.name), ["tech-spec.md"])
        XCTAssertEqual(world.nodes.values.filter { $0.kind == .process }.count, 5)
        XCTAssertEqual(world.nodes.values.filter { $0.kind == .connection }.count, 2)
        XCTAssertEqual(world.permissions.count, 1)
        XCTAssertEqual(Set(world.colors.keys), Set(sessions.map(\.id)))
    }

    func test_previewHubDecodesTheOtherWorlds() async throws {
        let empty = try await PreviewHub.fixture("empty").world()
        XCTAssertTrue(empty.nodes.isEmpty)
        let needsYou = try await PreviewHub.fixture("needs-you").world()
        XCTAssertEqual(needsYou.permissions.values.filter { $0.risk != .low }.count, 1)
        XCTAssertEqual(needsYou.permissions.count, 2)
    }

    func test_previewHubRefusesIntents() async {
        let hub = PreviewHub(world: World(at: .distantPast))
        let result = await hub.send(.focusTerminal(NodeID("n1")), from: SurfaceID("window"))
        XCTAssertEqual(result, .refused("A preview changes nothing."))
    }
}
#endif
