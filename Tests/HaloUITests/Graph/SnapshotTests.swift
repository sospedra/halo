import HaloKit
import HaloUI
import XCTest

final class SnapshotTests: XCTestCase {
    /// Renders busy.json offscreen with the sky, at the board's 1440 by 900, into .build/graph-busy.png.
    @MainActor func test_rendersBusyWorldSnapshot() throws {
        let world = try Scenes.world("busy")
        let (_, headless) = try Scenes.fitted(world, events: try Scenes.recentEvents(before: world.at))
        let image = try XCTUnwrap(headless.snapshot())
        XCTAssertEqual(image.width, 1440)
        XCTAssertEqual(image.height, 900)
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "graph-busy.png"))
    }

    /// Renders the crowded world of 90 sessions in 12 projects into .build/graph-crowded.png.
    @MainActor func test_rendersCrowdedWorldSnapshot() throws {
        let (_, headless) = try Scenes.fitted(try Scenes.world(file: "3e/crowded.json"))
        let image = try XCTUnwrap(headless.snapshot())
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "graph-crowded.png"))
    }
}
