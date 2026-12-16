import HaloKit
import HaloUI
import XCTest

final class SnapshotTests: XCTestCase {
    /// Renders busy.json offscreen with the sky, at the board's 1440 by 900, into .build/graph-busy.png.
    @MainActor func test_rendersBusyWorldSnapshot() throws {
        let world = try Scenes.world("busy")
        let scene = Scenes.scene(world)
        scene.record(try Scenes.recentEvents(before: world.at))
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: Motion.swell.seconds / 2)
        let image = try XCTUnwrap(headless.snapshot())
        XCTAssertEqual(image.width, 1440)
        XCTAssertEqual(image.height, 900)
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "graph-busy.png"))
    }
}
