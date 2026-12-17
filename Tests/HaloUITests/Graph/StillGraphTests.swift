import AppKit
import HaloKit
import HaloUI
import XCTest

/// The graph as it opens by default: still, with few things on it. A node takes a free place once and keeps it.
@MainActor final class StillGraphTests: XCTestCase {
    /// A scene with the options a new person has, drawn until the layout has placed every node.
    private func placed(_ world: World, options: GraphOptions = GraphOptions()) throws -> (GraphScene, Headless) {
        let scene = Scenes.scene(world, options: options)
        let headless = try XCTUnwrap(Headless(scene: scene))
        for frame in 0..<4 { headless.frame(at: Double(frame)) }
        return (scene, headless)
    }

    private func positions(_ scene: GraphScene) -> [NodeID: CGPoint] {
        var found: [NodeID: CGPoint] = [:]
        for id in scene.world.nodes.keys where scene.drawing(of: id)?.isGone == false { found[id] = scene.position(of: id) }
        return found
    }

    /// The busy world and the crowded world in still motion: no shape and no text of one node meets another's.
    func test_stillGraphHasNoOverlappingMarks() throws {
        for (name, world) in [("busy", try Scenes.world("busy")), ("crowded", try Scenes.world(file: "3e/crowded.json"))] {
            var options = GraphOptions()
            options.shown.processes = .all
            options.shown.dormantFor = nil
            let (scene, headless) = try placed(world, options: options)
            for step in 0..<3 {
                scene.fit(animated: false)
                headless.frame(at: 10 + Double(step))
                headless.frame(at: 10.5 + Double(step))
            }
            print("STILL \(name) zoom=\(scene.pose.zoom) nodes=\(positions(scene).count)")
            XCTAssertEqual(LayoutTests.overlaps(scene.marks(), world), [], name)
            XCTAssertTrue(scene.layout.current().asleep, name)
            try Checkout.writePNG(try XCTUnwrap(headless.snapshot()), to: Checkout.build.appending(path: "still-\(name).png"))
        }
    }
}
