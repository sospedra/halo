import HaloKit
import HaloUI
import XCTest

/// The force layout, the orbit, pinning and the camera.
@MainActor final class LayoutTests: XCTestCase {
    private func settled(_ name: String = "busy") throws -> (World, GraphScene) {
        let world = try Scenes.world(name)
        let scene = Scenes.scene(world)
        scene.layout.settle()
        try XCTUnwrap(Headless(scene: scene)).frame(at: 0)
        return (world, scene)
    }

    private func point(_ scene: GraphScene, _ world: World, _ name: String) throws -> CGPoint {
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == name }).id
        return try XCTUnwrap(scene.position(of: id), name)
    }

    func test_R1_theLayoutSettlesAndSleeps() throws {
        let (world, scene) = try settled()
        let frame = scene.layout.current()
        XCTAssertEqual(Set(frame.ids), Set(world.nodes.keys))
        XCTAssertTrue(frame.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertFalse(scene.layout.current().asleep, "owned things orbit their working owners")
    }

    func test_R1_eachProjectFormsOneCluster() throws {
        let (world, scene) = try settled()
        let webPerf = try point(scene, world, "web-perf")
        let sameProject = try point(scene, world, "auth-statechart")
        let otherProject = try point(scene, world, "halo-core")
        XCTAssertLessThan(hypot(webPerf.x - sameProject.x, webPerf.y - sameProject.y), hypot(webPerf.x - otherProject.x, webPerf.y - otherProject.y))
    }

    func test_R1_sessionsKeepApart() throws {
        let (world, scene) = try settled()
        let sessions = world.nodes.values.filter { $0.kind == .session }
        for a in sessions {
            for b in sessions where a.id.raw < b.id.raw {
                let pa = try XCTUnwrap(scene.position(of: a.id))
                let pb = try XCTUnwrap(scene.position(of: b.id))
                let ra = try XCTUnwrap(scene.drawing(of: a.id)).radius
                let rb = try XCTUnwrap(scene.drawing(of: b.id)).radius
                XCTAssertGreaterThan(Double(hypot(pa.x - pb.x, pa.y - pb.y)), ra + rb, "\(a.name) and \(b.name) overlap")
            }
        }
    }

    func test_R1_ownedThingsOrbitAWorkingOwner() throws {
        let layout = ForceLayout(runsInBackground: false)
        let owner = NodeID("owner")
        let owned = NodeID("owned")
        var topology = LayoutTopology()
        var center = LayoutNode(id: owner, radius: 40, charge: 1)
        center.project = ProjectID("p")
        var satellite = LayoutNode(id: owned, radius: 20, charge: 0.1)
        satellite.owner = owner
        topology.nodes = [center, satellite]
        topology.links = [LayoutLink(from: owner, to: owned, length: 60)]
        topology.projects = [ProjectID("p")]
        layout.load(topology)
        layout.settle()
        let before = try XCTUnwrap(layout.current().point(of: owned)) - (layout.current().point(of: owner) ?? .zero)
        layout.orbit([owned: owner])
        layout.advance(ticks: Int(LayoutMetrics.ticksPerSecond))
        let after = try XCTUnwrap(layout.current().point(of: owned)) - (layout.current().point(of: owner) ?? .zero)
        let turned = Double(atan2(after.y, after.x) - atan2(before.y, before.x))
        XCTAssertEqual(abs(remainder(turned, 2 * .pi)), Motion.orbitSpeed, accuracy: 0.01)
        layout.orbit([:])
        layout.settle()
        XCTAssertTrue(layout.current().asleep, "with no working owner the simulation sleeps")
    }

    func test_R1_aDroppedNodeStaysPinnedUntilFreed() throws {
        let (world, scene) = try settled()
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == "migrations" }).id
        let spot = CGPoint(x: 900, y: -600)
        scene.layout.pin(id, at: spot, dragging: false)
        scene.layout.settle()
        let pinned = try XCTUnwrap(scene.layout.current().point(of: id))
        XCTAssertEqual(Double(pinned.x), 900, accuracy: 0.01)
        XCTAssertEqual(Double(pinned.y), -600, accuracy: 0.01)
        XCTAssertTrue(scene.layout.isPinned(id))
        scene.layout.free(id)
        scene.layout.settle()
        XCTAssertFalse(scene.layout.isPinned(id))
        XCTAssertNotEqual(scene.layout.current().point(of: id), pinned)
    }

    func test_R1_fitShowsTheWholeGraphClearOfTheToolbar() throws {
        let (_, scene) = try settled()
        scene.fit(animated: false)
        let bounds = try XCTUnwrap(scene.contentBounds())
        let pose = scene.pose
        let halfWidth = scene.size.width / 2 / pose.zoom
        let halfHeight = scene.size.height / 2 / pose.zoom
        XCTAssertGreaterThanOrEqual(bounds.minX, pose.center.x - halfWidth)
        XCTAssertLessThanOrEqual(bounds.maxX, pose.center.x + halfWidth)
        XCTAssertGreaterThanOrEqual(bounds.minY, pose.center.y - halfHeight)
        XCTAssertLessThanOrEqual(bounds.maxY, pose.center.y + halfHeight)
        XCTAssertLessThanOrEqual(pose.zoom, Metrics.fitZoomLimit)
    }

    func test_R1_zoomStaysBetweenAQuarterAndFour() {
        var pose = CameraPose(center: .zero, zoom: 1)
        pose = pose.zoomed(by: 100, around: CGPoint(x: 10, y: 10))
        XCTAssertEqual(pose.zoom, 4)
        pose = pose.zoomed(by: 0.001, around: .zero)
        XCTAssertEqual(pose.zoom, 0.25)
    }

    func test_R1_zoomKeepsThePointUnderThePointer() {
        let pose = CameraPose(center: CGPoint(x: 100, y: 50), zoom: 1)
        let anchor = CGPoint(x: 300, y: -20)
        let zoomed = pose.zoomed(by: 2, around: anchor)
        XCTAssertEqual(zoomed.zoom, 2)
        XCTAssertEqual((anchor.x - zoomed.center.x) * zoomed.zoom, (anchor.x - pose.center.x) * pose.zoom, accuracy: 1e-9)
        XCTAssertEqual((anchor.y - zoomed.center.y) * zoomed.zoom, (anchor.y - pose.center.y) * pose.zoom, accuracy: 1e-9)
    }

    func test_R1_theCameraEasesIn350ms() throws {
        let (_, scene) = try settled()
        let headless = try XCTUnwrap(Headless(scene: scene))
        let target = CameraPose(center: CGPoint(x: 200, y: 100), zoom: 2)
        scene.move(to: target)
        headless.frame(at: 1)
        headless.frame(at: 1.175)
        XCTAssertNotEqual(scene.pose, target)
        headless.frame(at: 1.4)
        XCTAssertEqual(scene.pose, target)
    }

    func test_R1_aClickHitsASmallNodeWithin14Points() throws {
        let world = try Scenes.world("busy")
        var lone = World(at: world.at)
        let subagent = try XCTUnwrap(world.nodes.values.first { $0.name == "bundle-scan" })
        lone.nodes[subagent.id] = subagent
        let scene = Scenes.scene(lone)
        scene.layout.settle()
        try XCTUnwrap(Headless(scene: scene)).frame(at: 0)
        XCTAssertEqual(try XCTUnwrap(scene.drawing(of: subagent.id)).radius, 7)
        let center = try XCTUnwrap(scene.position(of: subagent.id))
        XCTAssertEqual(scene.node(at: CGPoint(x: center.x + 13.5, y: center.y)), subagent.id)
        XCTAssertNil(scene.node(at: CGPoint(x: center.x + 14.5, y: center.y)))
    }
}
