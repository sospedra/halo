import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

final class HistorySnapshotTests: XCTestCase {
    /// Renders the History screen of the busy day at 14:32 offscreen, at the board's 1440 by 900,
    /// into .build/history-busy.png: the sky, the replayed graph, the grain, the toolbar, then the History chrome.
    @MainActor func test_historyRendersBusyDaySnapshot() async throws {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        await window.open()
        window.history.scrub(to: HistoryWindow.at("14:32:00"))
        await window.history.settle()
        let image = try HistoryPicture.render(window)
        XCTAssertEqual(image.width, 1440)
        XCTAssertEqual(image.height, 900)
        XCTAssertEqual(window.history.caption.time, "14:32")
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "history-busy.png"))
    }

    /// Renders History at now, after two more sessions of the busy day stopped, into .build/history-sessions.png:
    /// the sky with no graph on it, the toolbar, the old sessions, the event list and the timeline.
    @MainActor func test_historyRendersOldSessionsSnapshot() async throws {
        let window = HistoryWindow(hub: try HistoryPicture.eveningHub())
        await window.open()
        let image = try HistoryPicture.render(window)
        XCTAssertEqual(window.history.sessions.count, 3)
        XCTAssertTrue(window.history.scene.marks().isEmpty, "no graph draws at now")
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "history-sessions.png"))
    }
}

/// The History screen as one picture. ImageRenderer draws no Liquid Glass, so the History panels draw
/// in the opaque glass tone that Reduce Transparency draws. The toolbar capsules show without their glass.
@MainActor enum HistoryPicture {
    /// The busy day after web-perf and halo-core stopped, so History lists three old sessions.
    static func eveningHub() throws -> ArchiveHub {
        let day = try ArchiveHub.busyDay()
        let stops = [("web-perf", "14:40:00"), ("halo-core", "14:45:00")].compactMap { name, time in
            day.live.nodes.values.first { $0.name == name }.map { node in
                Event(id: EventID("stop-" + name), at: HistoryWindow.at(time), provider: node.provider, subject: node.id, kind: .vanished)
            }
        }
        return day.adding(stops)
    }

    static func render(_ window: HistoryWindow) throws -> CGImage {
        let scene = window.history.scene
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        window.history.fit(animated: false)
        headless.frame(at: Motion.swell.seconds / 2)
        let base = try XCTUnwrap(headless.snapshot())
        let toolbar = try XCTUnwrap(chrome(Toolbar(model: window.model) { _ in }))
        let history = try XCTUnwrap(chrome(HistoryChrome(history: window.history).environment(\.historyOpaqueGlass, true)))
        return try compose(base, toolbar, history)
    }

    private static func chrome(_ view: some View) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: HistoryWindow.size.width, height: HistoryWindow.size.height).environment(\.colorScheme, .dark))
        renderer.scale = 1
        return renderer.cgImage
    }

    private static func compose(_ base: CGImage, _ toolbar: CGImage, _ history: CGImage) throws -> CGImage {
        let size = HistoryWindow.size
        let rect = CGRect(origin: .zero, size: size)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(base, in: rect)
        context.draw(toolbar, in: rect)
        context.draw(history, in: rect)
        return try XCTUnwrap(context.makeImage())
    }
}
