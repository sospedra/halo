import AppKit
import HaloKit
import HaloUI
import Metal
import SpriteKit
import SwiftUI

/// Renders a GraphScene offscreen through SKRenderer and Metal, as the window would, one frame at a time.
@MainActor final class Headless {
    let scene: GraphScene
    let size: CGSize
    let scale: CGFloat
    private let renderer: SKRenderer
    private let queue: MTLCommandQueue
    private let target: MTLTexture
    /// Frames rendered.
    private(set) var frames = 0
    /// SKRenderer reads a time of zero as unset, so scene time starts here.
    static let epoch: TimeInterval = 1_000

    init?(scene: GraphScene, scale: CGFloat = 1) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let size = scene.size
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false
        )
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        guard let target = device.makeTexture(descriptor: description) else { return nil }
        self.scene = scene
        self.size = size
        self.scale = scale
        self.queue = queue
        self.target = target
        renderer = SKRenderer(device: device)
        renderer.scene = scene
        renderer.ignoresSiblingOrder = true
    }

    /// Updates the scene to `time`, renders it and waits for the GPU. Returns the seconds it took.
    @discardableResult
    func frame(at time: TimeInterval) -> TimeInterval {
        let start = ContinuousClock.now
        renderer.update(atTime: Self.epoch + time)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let commands = queue.makeCommandBuffer() else { return 0 }
        renderer.render(withViewport: CGRect(x: 0, y: 0, width: target.width, height: target.height), commandBuffer: commands, renderPassDescriptor: pass)
        commands.commit()
        commands.waitUntilCompleted()
        frames += 1
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    /// The last frame, as an image with premultiplied alpha.
    func image() -> CGImage? {
        let width = target.width
        let height = target.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// The window as a person sees it: the sky, the scene, then the grain.
    func snapshot() -> CGImage? {
        let width = target.width
        let height = target.height
        guard
            let scene = image(),
            let sky = Self.render(SkyView(), size),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(sky, in: rect)
        context.draw(scene, in: rect)
        context.setBlendMode(.overlay)
        context.setAlpha(SkyMetrics.grainOpacity)
        let tile = CGFloat(SkyMetrics.grainTile)
        context.draw(Grain.tile, in: CGRect(x: 0, y: 0, width: tile, height: tile), byTiling: true)
        return context.makeImage()
    }

    static func render<V: View>(_ view: V, _ size: CGSize) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        return renderer.cgImage
    }

    /// The color of one pixel of the last frame, counted from the top left, unpremultiplied.
    func pixel(x: Int, y: Int) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        var bytes = [UInt8](repeating: 0, count: 4)
        target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        let alpha = Double(bytes[3]) / 255
        guard alpha > 0 else { return (0, 0, 0, 0) }
        return (Double(bytes[2]) / 255 / alpha, Double(bytes[1]) / 255 / alpha, Double(bytes[0]) / 255 / alpha, alpha)
    }
}

/// Paths of this checkout, found from this file: Tests/HaloUITests/Graph/Support/Headless.swift.
enum Checkout {
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let fixtures = root.appending(path: "Fixtures")
    static let build = root.appending(path: ".build")

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let representation = NSBitmapImageRep(cgImage: image)
        guard let data = representation.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
