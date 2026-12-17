import AppKit
import HaloUI
import SwiftUI
import XCTest

/// The Halo mark at launch and as the app icon. Both are the session ring of the Welcome step.
@MainActor final class LaunchMarkTests: XCTestCase {
    static let size = CGSize(width: 480, height: 320)

    /// The alpha of one pixel, 0...1, counted from the top left.
    func alpha(_ image: CGImage, x: Int, y: Int) throws -> Double {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return Double(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent)
    }

    /// One frame of the launch layer over a window of `size`, at one pixel per point.
    func frame(_ launch: LaunchMark, after seconds: TimeInterval) throws -> CGImage {
        let picture = try XCTUnwrap(HaloMark.launch(scale: 1))
        let view = LaunchMarkFrame(opacity: launch.opacity(after: seconds), picture: picture)
        let renderer = ImageRenderer(content: view.frame(width: Self.size.width, height: Self.size.height))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    func center(_ image: CGImage) throws -> Double {
        try alpha(image, x: image.width / 2, y: image.height / 2)
    }

    /// How light one pixel is, 0...1, counted from the top left.
    func light(_ image: CGImage, x: Int, y: Int) throws -> Double {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return Double(try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)).brightnessComponent)
    }

    /// The mark shows centred over the sky from the first frame, for about a second. Then it fades, and then
    /// the layer is clear: only the graph under it shows. The layer never waits for the graph.
    func test_launchShowsTheMarkThenTheGraph() throws {
        let launch = LaunchMark(reduceMotion: false)
        let hold = Motion.Launch.hold
        XCTAssertTrue((0.8...1.2).contains(hold), "the mark holds for about one second")

        XCTAssertEqual(launch.opacity(after: 0), 1)
        XCTAssertEqual(launch.opacity(after: hold - 0.01), 1)
        let steps = stride(from: 0.0, through: launch.length + 0.5, by: 0.01).map(launch.opacity)
        XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 }, "the mark never comes back")
        XCTAssertTrue(steps.contains { $0 > 0.2 && $0 < 0.8 }, "the mark fades")
        XCTAssertEqual(launch.opacity(after: launch.length), 0)
        XCTAssertFalse(launch.isOver(after: launch.length - 0.01))
        XCTAssertTrue(launch.isOver(after: launch.length))
        XCTAssertLessThan(launch.length, 2, "the graph is alone within two seconds")

        let first = try frame(launch, after: 0)
        XCTAssertEqual(try center(first), 1, accuracy: 0.02, "the mark is solid")
        XCTAssertEqual(try alpha(first, x: 4, y: 4), 1, accuracy: 0.02, "the sky is behind the mark")
        XCTAssertGreaterThan(try light(first, x: first.width / 2, y: first.height / 2), try light(first, x: 4, y: 4) + 0.3,
                             "the mark is in the middle of the sky")
        let fading = try frame(launch, after: hold + Motion.Launch.fade.seconds / 2)
        for (x, y) in [(fading.width / 2, fading.height / 2), (4, 4)] {
            let share = try alpha(fading, x: x, y: y)
            XCTAssertTrue(share > 0.2 && share < 0.8, "half way through the fade the graph shows through: \(share)")
        }
        let after = try frame(launch, after: launch.length)
        XCTAssertEqual(try center(after), 0, "only the graph shows")
        XCTAssertEqual(try alpha(after, x: 4, y: 4), 0, "only the graph shows")
    }

    /// Reduce Motion: the mark shows, then it is gone. It never draws half there.
    func test_launchMarkDoesNotFadeWithReduceMotion() throws {
        let launch = LaunchMark(reduceMotion: true)
        let steps = stride(from: 0.0, through: 3, by: 0.005).map(launch.opacity)
        XCTAssertTrue(steps.allSatisfy { $0 == 0 || $0 == 1 })
        XCTAssertEqual(launch.opacity(after: Motion.Launch.hold - 0.01), 1)
        XCTAssertEqual(launch.opacity(after: Motion.Launch.hold), 0)
        XCTAssertEqual(launch.length, Motion.Launch.hold)
        XCTAssertEqual(try center(frame(launch, after: 0.5)), 1, accuracy: 0.02)
        XCTAssertEqual(try center(frame(launch, after: Motion.Launch.hold)), 0)
    }

    /// The mark is one square picture with clear corners: a ring around a disc, with its glow.
    func test_markIsTheSessionRing() throws {
        let mark = try XCTUnwrap(HaloMark.image(scale: 2))
        XCTAssertEqual(mark.width, mark.height)
        XCTAssertEqual(try center(mark), 1, accuracy: 0.02, "the disc")
        XCTAssertEqual(try alpha(mark, x: 0, y: 0), 0, "a clear corner")
        let glow = try alpha(mark, x: mark.width / 2, y: mark.height / 8)
        XCTAssertTrue(glow > 0 && glow < 0.5, "the glow fades out past the ring: \(glow)")
    }

    /// The app icon: the mark on a rounded plate of sky. The corners of the canvas stay clear.
    func test_iconIsTheMarkOnARoundedPlate() throws {
        for pixels in [16, 256, 1024] {
            let icon = try XCTUnwrap(HaloMark.icon(pixels: pixels))
            XCTAssertEqual([icon.width, icon.height], [pixels, pixels])
            XCTAssertEqual(try center(icon), 1, accuracy: 0.02)
            XCTAssertEqual(try alpha(icon, x: 0, y: 0), 0, "the plate has round corners")
            XCTAssertEqual(try alpha(icon, x: pixels - 1, y: pixels - 1), 0)
        }
        let icon = try XCTUnwrap(HaloMark.icon(pixels: 1024))
        XCTAssertEqual(try alpha(icon, x: 512, y: 150), 1, accuracy: 0.02, "the plate is solid sky inside its edge")
    }

    /// The icon file stays under 400 KB: it holds each size in points, and one picture of 512 pixels, for the
    /// 512 point size. The files are the pictures `iconutil` packs, so their bytes are the bytes of the icon.
    func test_iconFilesFitTheBudgetAndKeepThe512PointSize() throws {
        let files = AppIcon.files
        XCTAssertEqual(files.map(\.name), [
            "icon_16x16.png", "icon_16x16@2x.png", "icon_32x32.png", "icon_32x32@2x.png", "icon_128x128.png",
            "icon_128x128@2x.png", "icon_256x256.png", "icon_512x512.png",
        ])
        XCTAssertEqual(files.map(\.pixels), [16, 32, 32, 64, 128, 256, 256, 512])
        let large = try XCTUnwrap(HaloMark.icon(pixels: 512))
        XCTAssertEqual([large.width, large.height], [512, 512], "512 points draw from 512 pixels of their own")

        let bytes = try files.map { file in
            let image = try XCTUnwrap(HaloMark.icon(pixels: file.pixels), file.name)
            return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), file.name).count
        }
        XCTAssertLessThan(bytes.reduce(0, +), 400 * 1024, "the pictures of the icon: \(bytes)")
    }
}
