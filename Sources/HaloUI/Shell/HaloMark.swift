import AppKit
import HaloKit

/// The Halo mark: the working session of the Welcome step, with no name. CoreGraphics composes it from the
/// graph's own bitmaps, so it needs no screen and no GPU. The launch mark and the app icon are this one picture.
@MainActor public enum HaloMark {
    /// A picture and the pixels it holds per point on screen.
    public struct Picture {
        public let image: CGImage
        public let scale: CGFloat
    }

    /// The picture the launch mark last drew. A picture of the window reads it, and never draws one.
    public private(set) static var drawn: Picture?

    /// The mark on a clear square that holds its glow, at `scale` pixels per point.
    public static func image(scale: CGFloat) -> CGImage? {
        let drawing = SampleSky.drawing(SampleSky.mark)
        let side = 2 * Specimens.reach(drawing.radius)
        return Canvas(size: CGSize(width: side, height: side), scale: scale).image { context in
            MarkParts(drawing: drawing, scale: scale).draw(in: context)
        }
    }

    /// The launch mark for a screen of `scale` pixels per point, drawn once.
    public static func launch(scale: CGFloat) -> Picture? {
        if let drawn, drawn.scale == scale { return drawn }
        drawn = image(scale: scale * Metrics.Launch.magnification).map { Picture(image: $0, scale: scale) }
        return drawn
    }

    /// Lets the launch picture go once the launch is over.
    public static func forget() {
        drawn = nil
    }

    /// The app icon of `pixels` by `pixels`: the mark on a rounded plate of sky, on the grid of a macOS icon.
    public static func icon(pixels: Int) -> CGImage? {
        let master = AppIcon.master
        guard let mark = image(scale: AppIcon.markScale) else { return nil }
        let plate = Canvas(size: CGSize(width: master, height: master), scale: 1).image { context in
            AppIcon.draw(mark, in: context)
        }
        guard let plate, pixels != Int(master) else { return plate }
        return Canvas(size: CGSize(width: pixels, height: pixels), scale: 1).image { context in
            let half = CGFloat(pixels) / 2
            context.draw(plate, in: CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half))
        }
    }
}

/// The bitmaps of the mark, back to front, as NodeSprite stacks them: glow, body, the soft copy of the dot, the dot.
@MainActor struct MarkParts {
    let drawing: NodeDrawing
    let scale: CGFloat

    private var geometry: SessionGeometry { SessionGeometry(ringRadius: drawing.radius) }
    private var seat: CGPoint { polar(geometry.ringRadius, SessionGeometry.gapCenter) }

    func draw(in context: CGContext) {
        glow(in: context)
        place(SessionRaster.body(SessionBodyKey(drawing, scale: scale)), at: .zero, in: context)
        let halo = geometry.dotRadius * DotStyle.workingHalo
        context.setAlpha(ShapeDetail.softDotOpacity)
        place(SoftRaster.softSpectrum(radius: halo, scale: scale), at: seat, in: context)
        context.setAlpha(1)
        place(SoftRaster.spectrumDot(radius: geometry.dotRadius * DotStyle.working.scale, scale: scale), at: seat, in: context)
    }

    /// The white blurred disc, tinted as the sprite tints it.
    private func glow(in context: CGContext) {
        let soft = scale * TextureStore.softScale
        guard let tones = drawing.tones,
              let disc = SoftRaster.blurredDisc(radius: geometry.glowRadius.rounded(), blur: geometry.glowBlur.rounded(), scale: soft),
              let mask = SoftRaster.grayMask(disc)
        else { return }
        let side = CGFloat(disc.width) / soft
        let box = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        context.saveGState()
        context.clip(to: box, mask: mask)
        context.setFillColor(tones.light.mix(tones.deep, ShapeMetrics.glowMix).opacity(drawing.glow).cgColor)
        context.fill(box)
        context.restoreGState()
    }

    /// Draws a bitmap of `scale` pixels per point with its center on the point.
    private func place(_ image: CGImage?, at point: CGPoint, in context: CGContext) {
        guard let image else { return }
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        context.draw(image, in: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height))
    }
}

/// The app icon on Apple's grid for a macOS icon: a canvas of 1024, a plate of 824 with round corners and a
/// soft shadow under it. `scripts/bundle-app` turns the files into Halo.icns, so no picture lives in the repository.
public enum AppIcon {
    /// One file of an iconset.
    public struct File: Sendable, Equatable {
        public let name: String
        public let pixels: Int
    }

    /// The files `iconutil` takes: five sizes in points, and the three small ones at two pixels per point too.
    /// A picture of 512 pixels takes about 200 KB and one of 1024 pixels about 760 KB, so the icon holds one
    /// picture of 512 pixels and none of 1024. That keeps Halo.icns under 400 KB. A display with two pixels
    /// per point draws 256 points from the 512 pixels, and scales them up for 512 points.
    public static let files: [File] = [16, 32, 128].flatMap { [file($0), file($0, pixelsPerPoint: 2)] } + [file(256), file(512)]

    static func file(_ points: Int, pixelsPerPoint: Int = 1) -> File {
        let scale = pixelsPerPoint == 1 ? "" : "@\(pixelsPerPoint)x"
        return File(name: "icon_\(points)x\(points)\(scale).png", pixels: points * pixelsPerPoint)
    }

    static let master: CGFloat = 1024
    static let plate: CGFloat = 824
    static let corner: CGFloat = 185.4
    static let shadow = (offset: CGSize(width: 0, height: -10), blur: CGFloat(20), tone: Tone.black.opacity(0.3))
    /// The mark draws at this many pixels per point, so its ring spans a little over half the plate.
    static let markScale: CGFloat = 5
    /// The sky of the plate: sky.tone in the middle, sky.base at the corners, under the color field of the mark.
    static let fieldOpacity = 0.9

    /// Draws the plate and the mark around the origin of a canvas of `master` pixels.
    @MainActor static func draw(_ mark: CGImage, in context: CGContext) {
        let box = CGRect(x: -plate / 2, y: -plate / 2, width: plate, height: plate)
        let shape = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
        context.saveGState()
        context.setShadow(offset: shadow.offset, blur: shadow.blur, color: shadow.tone.cgColor)
        context.addPath(shape)
        context.setFillColor(Tokens.Sky.base.cgColor)
        context.fillPath()
        context.restoreGState()
        context.addPath(shape)
        context.clip()
        sky(in: context)
        let side = CGFloat(mark.width)
        context.draw(mark, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
    }

    @MainActor private static func sky(in context: CGContext) {
        let session = SampleSky.world.nodes[SampleSky.mark]
        let field = session.flatMap { SampleSky.context.tones(of: $0) }?.skyField ?? Tokens.Sky.tone
        let reach = plate * 2.0.squareRoot() / 2
        for tones in [[Tokens.Sky.tone, Tokens.Sky.base], [field.opacity(fieldOpacity), field.opacity(0)]] {
            guard let ramp = gradient(tones, [0, 1]) else { continue }
            context.drawRadialGradient(ramp, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: reach, options: [])
        }
    }
}
