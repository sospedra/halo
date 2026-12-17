import AppKit
import HaloUI
import Metal
import SpriteKit
import SwiftUI

/// The window content as a person sees it: the sky, the graph scene at its view's frame, the grain,
/// then the chrome, at the screen's scale. The scene draws through Metal, which `cacheDisplay` leaves out,
/// so it renders offscreen through SKRenderer, and the chrome renders through ImageRenderer.
/// ImageRenderer draws no Liquid Glass, so the capsules show without it, and the History panels draw opaque.
/// In History the scene is the graph as it was, which is empty at now.
@MainActor enum WindowSnapshot {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    enum Failure: Error {
        case noGPU
        case noReadback
        case noSky
        case noCanvas
        case noPNG
    }

    static func write(shell: Shell, to file: URL) throws {
        let sky = SkyLook(settings: shell.settings.values)
        let image = shell.model.ui.isHistory
            ? try compose(Shot(scene: shell.history.scene, sky: sky, window: shell.window), chrome: historyChrome(shell))
            : try compose(Shot(scene: shell.scene, sky: sky, window: shell.window), chrome: chrome(shell))
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw Failure.noPNG }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    /// What the window shows over History's sky: its panels, the toolbar and the overlays, then its inspector.
    private static func historyChrome(_ shell: Shell) -> some View {
        ZStack(alignment: .trailing) {
            HistoryChrome(history: shell.history).environment(\.historyOpaqueGlass, true)
            ShellChrome(shell: shell, picture: true)
            HistoryInspector(history: shell.history)
        }
    }

    /// The chrome, under the launch mark while the launch lasts.
    private static func chrome(_ shell: Shell) -> some View {
        ZStack {
            ShellChrome(shell: shell, picture: true)
            LaunchMarkLayer(since: shell.launched, sky: SkyLook(settings: shell.settings.values))
        }
    }

    private static func compose(_ shot: Shot, chrome: some View) throws -> CGImage {
        let frames = Frames(shot.scene, in: shot.window)
        let look = shot.sky
        let canvas = frames.pixels(CGRect(origin: .zero, size: frames.content))
        let graph = try SceneImage.render(shot.scene, pixels: frames.pixels(frames.graph).size)
        let overlay = render(chrome, frames)
        let sky = ImageRenderer(content: SkyView(look: look).frame(width: frames.content.width, height: frames.content.height))
        sky.scale = frames.scale
        guard let background = sky.cgImage else { throw Failure.noSky }
        guard let context = context(canvas.size) else { throw Failure.noCanvas }
        context.draw(background, in: canvas)
        context.draw(graph, in: frames.pixels(frames.graph))
        drawGrain(in: context, scale: frames.scale, opacity: look.grain)
        if let overlay {
            context.setBlendMode(.normal)
            context.setAlpha(1)
            context.draw(overlay, in: canvas)
        }
        guard let image = context.makeImage() else { throw Failure.noCanvas }
        return image
    }

    private static func render(_ view: some View, _ frames: Frames) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: frames.content.width, height: frames.content.height).environment(\.colorScheme, .dark))
        renderer.scale = frames.scale
        return renderer.cgImage
    }

    private static func context(_ size: CGSize) -> CGContext? {
        CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// GrainView tiles the texture at one pixel per point, in overlay mode.
    private static func drawGrain(in context: CGContext, scale: CGFloat, opacity: Double) {
        let tile = CGFloat(SkyMetrics.grainTile) * scale
        context.setBlendMode(.overlay)
        context.setAlpha(opacity)
        context.draw(Grain.tile, in: CGRect(x: 0, y: 0, width: tile, height: tile), byTiling: true)
    }
}

/// One picture: the scene under the chrome, the sky behind it, and the window it is a picture of.
@MainActor struct Shot {
    let scene: GraphScene
    let sky: SkyLook
    let window: NSWindow?
}

/// The window content's size and the graph view's frame in it, in points from the bottom left.
/// A scene that no view hosts, such as History's at now, fills the window.
@MainActor struct Frames {
    let content: CGSize
    let graph: CGRect
    let scale: CGFloat

    init(_ scene: GraphScene, in window: NSWindow?) {
        scale = scene.textureScale
        guard let view = scene.view, let root = view.window?.contentView else {
            content = window?.contentView?.bounds.size ?? scene.size
            graph = CGRect(origin: .zero, size: content)
            return
        }
        let frame = view.convert(view.bounds, to: root)
        content = root.bounds.size
        graph = CGRect(x: frame.minX, y: root.isFlipped ? root.bounds.height - frame.maxY : frame.minY, width: frame.width, height: frame.height)
    }

    func pixels(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
    }
}

/// One frame of a scene, rendered offscreen into a Metal texture and read back.
@MainActor enum SceneImage {
    /// The scene keeps its size: `.fill` stops SKRenderer from resizing it to the offscreen viewport.
    static func render(_ scene: GraphScene, pixels: CGSize) throws -> CGImage {
        let width = Int(pixels.width)
        let height = Int(pixels.height)
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let target = texture(device, width: width, height: height), let commands = queue.makeCommandBuffer()
        else { throw WindowSnapshot.Failure.noGPU }
        let mode = scene.scaleMode
        scene.scaleMode = .fill
        defer { scene.scaleMode = mode }
        let renderer = SKRenderer(device: device)
        renderer.scene = scene
        renderer.ignoresSiblingOrder = true
        settle(renderer)
        renderer.render(withViewport: CGRect(x: 0, y: 0, width: width, height: height), commandBuffer: commands, renderPassDescriptor: pass(target))
        commands.commit()
        commands.waitUntilCompleted()
        guard let image = read(target) else { throw WindowSnapshot.Failure.noReadback }
        return image
    }

    /// A covered window draws no frames, so tweens and layout reads wait. The snapshot steps 1.5 s of frames first.
    static let settleFrames = 90
    static let frameRate = 60.0

    private static func settle(_ renderer: SKRenderer) {
        let start = CACurrentMediaTime()
        for frame in 0...settleFrames { renderer.update(atTime: start + Double(frame) / frameRate) }
    }

    private static func texture(_ device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        return device.makeTexture(descriptor: description)
    }

    private static func pass(_ target: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    /// The texture's BGRA bytes, premultiplied, as an image.
    private static func read(_ target: MTLTexture) -> CGImage? {
        let width = target.width
        let height = target.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: WindowSnapshot.sRGB, bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
