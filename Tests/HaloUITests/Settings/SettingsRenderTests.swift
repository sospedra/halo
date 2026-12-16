import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// Renders the shortcuts sheet and each settings pane offscreen into .build/shortcuts/, to read beside
/// the Shortcuts and Settings boards. AppKit draws the controls, so the views render through a window.
@MainActor final class SettingsRenderTests: XCTestCase {
    static let folder = Checkout.build.appending(path: "shortcuts")

    func test_rendersSettingsPanesAndTheShortcutsSheet() throws {
        let store = SettingsStore()
        store.show(try Scenes.world("busy"))
        for pane in SettingsPane.allCases {
            store.pane = pane
            let image = try Self.render(SettingsView(store: store).environment(\.colorScheme, .dark), SettingsMetrics.window)
            XCTAssertGreaterThan(image.width, 0)
            try Checkout.writePNG(image, to: Self.folder.appending(path: "settings-\(pane.rawValue).png"))
        }
        let sheet = ZStack { Tokens.Sky.tone.color; ShortcutSheet(close: {}, customize: {}) }.environment(\.keyMap, store.keyMap)
        try Checkout.writePNG(try Self.drawn(sheet, Scenes.board), to: Self.folder.appending(path: "sheet.png"))
        let world = try Scenes.world("busy")
        let palette = ZStack(alignment: .top) { Tokens.Sky.tone.color; SearchPalette(mode: .search, world: world) { _ in }.padding(.top, ShortcutMetrics.paletteTop) }
        try Checkout.writePNG(try Self.drawn(palette, Scenes.board), to: Self.folder.appending(path: "search.png"))
    }

    /// Glass draws through the window server, so the sheet renders through ImageRenderer, without glass.
    static func drawn(_ view: some View, _ size: CGSize) throws -> CGImage {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        renderer.scale = 2
        return try XCTUnwrap(renderer.cgImage)
    }

    static func render(_ view: some View, _ size: CGSize) throws -> CGImage {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.cgImage)
    }
}
