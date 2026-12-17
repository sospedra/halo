import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The zoom buttons at the bottom right of the graph: Zoom to fit, Actual size, Zoom in and Zoom out.
@MainActor final class ZoomButtonTests: XCTestCase {
    private static let inspector = InspectorMetrics.width + 2 * InspectorMetrics.margin

    /// The toolbar in a window of a size, with the inspector open, and the keys its buttons send.
    private func toolbar(_ size: CGSize, _ stage: AuditScreens.Stage, sent: @escaping @MainActor (String) -> Void) -> ScreenAudit {
        ScreenAudit("zoom", backdrop: Backdrop(size: size, sky: stage.sky), content: Toolbar(model: stage.model, inspector: Self.inspector, key: sent))
    }

    private func buttons(_ audit: ScreenAudit) throws -> [(control: ZoomControl, item: AXItem)] {
        try ZoomControl.allCases.map { control in
            (control, try XCTUnwrap(audit.elements.first { $0.role == "AXButton" && $0.name == control.title }, control.title))
        }
    }

    /// Each button moves the camera as its name says, with the moves the keys make. The toolbar shows the four
    /// as icons with a name and a tooltip, at the bottom right, clear of the usage capsule and of the inspector,
    /// also in the smallest window.
    func test_zoomButtonsMoveTheCamera() throws {
        let stage = try AuditScreens.stage("busy")
        try moveTheCamera(stage.world)
        var sent: [String] = []
        for size in [Scenes.board, Metrics.minimumWindow] {
            let audit = toolbar(size, stage) { sent.append($0) }
            let usage = try XCTUnwrap(audit.elements.first { $0.name.contains("tokens") }, "the usage capsule")
            let found = try buttons(audit)
            for (control, item) in found {
                let frame = audit.localFrame(item.frame)
                XCTAssertNotNil(NSImage(systemSymbolName: control.symbol, accessibilityDescription: nil), "\(control.symbol) is an SF Symbol")
                XCTAssertEqual(item.help?.hasPrefix(control.title), true, "\(control.title) has a tooltip")
                XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), Metrics.hitArea, control.title)
                XCTAssertFalse(frame.intersects(audit.localFrame(usage.frame)), "\(control.title) covers the usage capsule at \(size.width)")
                XCTAssertLessThanOrEqual(frame.maxX, size.width - Self.inspector, "\(control.title) sits under the inspector at \(size.width)")
                XCTAssertGreaterThan(frame.midY, size.height / 2, "\(control.title) sits at the bottom")
                XCTAssertGreaterThan(frame.minX, audit.localFrame(usage.frame).minX, "\(control.title) sits right of the usage capsule's start")
            }
            XCTAssertEqual(found.first { $0.control == .zoomIn }?.item.help, KeyMap.standard.tooltip(.zoomIn, title: "Zoom in"))
            sent = []
            for (_, item) in found { XCTAssertTrue(item.press()) }
            XCTAssertEqual(sent, [KeyCommand.fit.name, ZoomControl.actualSize.rawValue, KeyCommand.zoomIn.name, KeyCommand.zoomOut.name])
        }
        XCTAssertEqual(ZoomControl.named(ZoomControl.actualSize.key), .actualSize, "the window runs Actual size itself")
        XCTAssertNil(ZoomControl.named(ZoomControl.fit.key), "the other three are keys of the UI chart")
    }

    private func moveTheCamera(_ world: World) throws {
        let scene = Scenes.scene(world, options: GraphOptions())
        let headless = try XCTUnwrap(Headless(scene: scene))
        var time = 0.0
        let rest = {
            for _ in 0..<40 {
                time += 1.0 / 60
                headless.frame(at: time)
            }
        }
        rest()
        scene.move(to: CameraPose(center: CGPoint(x: 120, y: -80), zoom: 0.8), animated: false)
        ZoomControl.zoomIn.perform(on: scene)
        XCTAssertEqual(scene.pose.zoom, 0.8 * ShortcutMetrics.zoomStep, accuracy: 1e-9)
        XCTAssertEqual(scene.pose.center, CGPoint(x: 120, y: -80), "a zoom button zooms around the middle of the window")
        ZoomControl.zoomOut.perform(on: scene)
        ZoomControl.zoomOut.perform(on: scene)
        XCTAssertEqual(scene.pose.zoom, 0.8 / ShortcutMetrics.zoomStep, accuracy: 1e-9)
        ZoomControl.actualSize.perform(on: scene)
        rest()
        XCTAssertEqual(scene.pose, CameraPose(center: CGPoint(x: 120, y: -80), zoom: 1), "Actual size shows the graph at zoom 1")
        ZoomControl.fit.perform(on: scene)
        rest()
        let bounds = try XCTUnwrap(scene.contentBounds())
        let free = GraphChrome().free(in: scene.size)
        XCTAssertEqual(scene.pose.zoom, CameraPose.fit(bounds, into: free, of: scene.size).zoom, accuracy: 0.01, "Zoom to fit fits the graph")
        let view = ViewSpace(scene: scene)
        XCTAssertTrue(free.insetBy(dx: -1, dy: -1).contains(view.rect(bounds)), "the whole graph shows, clear of the chrome")
    }
}
