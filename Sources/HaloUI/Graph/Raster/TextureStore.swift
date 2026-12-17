import HaloKit
import SpriteKit

/// A texture and the size in points its sprite takes.
struct Sized {
    let texture: SKTexture
    let size: CGSize

    /// The bytes of its pixels. SpriteKit keeps them once in memory and once on the GPU.
    var bytes: Int {
        let pixels = texture.size()
        return Int(pixels.width * pixels.height) * 4
    }

    /// Pixels per point along its width.
    var density: CGFloat { size.width > 0 ? texture.size().width / size.width : 0 }
}

/// Every texture of the graph, made once and shared by all sprites with the same key,
/// so SpriteKit can batch each kind into few draw calls.
@MainActor final class TextureStore {
    /// Pixels per point of crisp textures at zoom 1: the screen scale.
    var scale: CGFloat {
        didSet {
            guard scale != oldValue else { return }
            recent = Generation()
            older = Generation()
        }
    }
    /// How much finer than the screen scale the next crisp textures draw, as the zoom asks: 2 at zoom 2,
    /// a half at zoom 0.5. A sprite sets it before it asks for its textures.
    var sharpness: CGFloat = 1
    /// Soft textures hold little detail, so they draw at a fraction of the scale.
    static let softScale: CGFloat = 0.5
    static let fieldScale: CGFloat = 0.125
    /// The textures of one generation: this many at most, and this many bytes of pixels.
    static let limit = 256
    static let budget = 12 << 20
    /// No crisp texture is wider than this many pixels, however close the zoom.
    static let widest: CGFloat = 1_024
    /// The steps the sharpness takes, so a zoom draws new textures a few times, not at every level.
    static let steps: [CGFloat] = [0.5, 1, 1.5, 2, 3, 4]

    /// The smallest step that draws sharp at a zoom.
    static func sharpness(for zoom: CGFloat) -> CGFloat { steps.first { $0 >= zoom } ?? steps[steps.count - 1] }

    struct Generation {
        var textures: [AnyHashable: Sized] = [:]
        var bytes = 0
    }

    /// Two generations. When `recent` fills it becomes `older`, and the generation before goes. A texture asked
    /// for again moves back to `recent`. A busy day changes captions and rings all day, and without this the
    /// store kept every old one: SpriteKit holds each texture's pixels in memory as well as on the GPU.
    /// A sprite keeps its own texture, so nothing on screen changes when the store lets one go.
    private var recent = Generation()
    private var older = Generation()
    /// Textures drawn so far.
    private(set) var drawn = 0

    init(scale: CGFloat) { self.scale = scale }

    /// Pixels per point of what scales with the scene: shapes, names and dots.
    var pixels: CGFloat { scale * sharpness }
    /// Pixels per point of what keeps its size on screen below zoom 1: captions and labels.
    var textPixels: CGFloat { scale * max(1, sharpness) }

    /// Pixels per point for a bitmap of a side in points, within the widest texture.
    func pixels(side: CGFloat) -> CGFloat { min(pixels, max(min(scale, pixels), Self.widest / max(side, 1))) }

    func cached(_ key: AnyHashable, _ make: () -> Sized?) -> Sized? {
        if let hit = recent.textures[key] { return hit }
        if let kept = older.textures.removeValue(forKey: key) {
            older.bytes -= kept.bytes
            return keep(kept, for: key)
        }
        guard let made = make() else { return nil }
        drawn += 1
        return keep(made, for: key)
    }

    private func keep(_ sized: Sized, for key: AnyHashable) -> Sized {
        if recent.textures.count >= Self.limit || recent.bytes >= Self.budget {
            older = recent
            recent = Generation()
        }
        recent.textures[key] = sized
        recent.bytes += sized.bytes
        return sized
    }

    /// The bytes of the textures the store keeps, beyond what the sprites show.
    var bytes: Int { recent.bytes + older.bytes }

    func sized(_ image: CGImage?, _ size: CGSize) -> Sized? {
        guard let image else { return nil }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .linear
        return Sized(texture: texture, size: size)
    }

    func sized(_ image: CGImage?, scale: CGFloat) -> Sized? {
        guard let image else { return nil }
        return sized(image, CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }

    func sessionBody(_ drawing: NodeDrawing) -> Sized? {
        let side = CGFloat(2 * (SessionGeometry(ringRadius: drawing.radius).teammateRadius + 2))
        let key = SessionBodyKey(drawing, scale: pixels(side: side))
        return cached(key) { sized(SessionRaster.body(key), scale: key.scale) }
    }

    func shape(_ drawing: NodeDrawing) -> Sized? {
        let key = ShapeKey(drawing, scale: pixels)
        return cached(key) { sized(ShapeRaster.image(key), scale: key.scale) }
    }

    /// A white blurred disc. Sprites tint it with their tone.
    func glow(radius: Double, blur: Double) -> Sized? {
        let key = ["glow", Int(radius.rounded()), Int(blur.rounded())] as [AnyHashable]
        let soft = scale * Self.softScale
        return cached(key) { sized(SoftRaster.blurredDisc(radius: radius.rounded(), blur: blur.rounded(), scale: soft), scale: soft) }
    }

    func field(radius: Double) -> Sized? {
        let bucket = (radius / 8).rounded() * 8
        let key = ["field", Int(bucket)] as [AnyHashable]
        return cached(key) {
            sized(SoftRaster.blurredDisc(radius: bucket, blur: SkyMetrics.fieldBlur, scale: Self.fieldScale), scale: Self.fieldScale)
        }
    }

    func dot(radius: Double, tone: Tone) -> Sized? {
        let pixels = pixels
        let key = ["dot", Int((radius * 4).rounded()), tone, pixels] as [AnyHashable]
        return cached(key) { sized(SoftRaster.dot(radius: radius, tone: tone, scale: pixels), scale: pixels) }
    }

    func spectrum(radius: Double) -> Sized? {
        let pixels = pixels
        let key = ["spectrum", Int((radius * 4).rounded()), pixels] as [AnyHashable]
        return cached(key) { sized(SoftRaster.spectrumDot(radius: radius, scale: pixels), scale: pixels) }
    }

    func softSpectrum(radius: Double) -> Sized? {
        let key = ["softSpectrum", Int((radius * 4).rounded())] as [AnyHashable]
        return cached(key) { sized(SoftRaster.softSpectrum(radius: radius, scale: scale), scale: scale) }
    }

    /// A line that keeps its size on screen below zoom 1: a caption, a label or a note.
    func caption(_ line: CaptionLine) -> Sized? {
        let pixels = textPixels
        let key = ["caption", line, pixels] as [AnyHashable]
        return cached(key) {
            guard let (image, size) = TextRaster.image(line, scale: pixels) else { return nil }
            return sized(image, size)
        }
    }

    /// A straight name. Its glyphs grow below zoom 1, so it draws at the pixels of the scene.
    func name(_ line: CaptionLine) -> Sized? {
        let pixels = pixels
        let key = ["straight", line, pixels] as [AnyHashable]
        return cached(key) {
            guard let (image, size) = TextRaster.image(line, scale: pixels) else { return nil }
            return sized(image, size)
        }
    }

    func curvedName(_ line: CaptionLine, radius: Double) -> Sized? {
        let pixels = pixels(side: CGFloat(2 * (radius + 4)))
        let key = ["name", line, Int((radius * 2).rounded()), pixels] as [AnyHashable]
        return cached(key) {
            guard let (image, size) = CurvedName(line: CurvedName.fitted(line, radius: radius), radius: radius).image(scale: pixels) else { return nil }
            return sized(image, size)
        }
    }

    func arrow(tone: Tone) -> Sized? {
        let pixels = pixels
        let key = ["arrow", tone, pixels] as [AnyHashable]
        return cached(key) { sized(ArrowRaster.image(tone: tone, scale: pixels), scale: pixels) }
    }

    func badge() -> Sized? {
        let pixels = pixels
        return cached(["badge", pixels] as [AnyHashable]) { sized(BadgeRaster.image(scale: pixels), scale: pixels) }
    }

    /// A small white square. Lines and bars stretch it.
    func plain() -> SKTexture {
        cached("plain") { sized(SoftRaster.whiteImage(alpha: Array(repeating: 255, count: 16), side: 4), CGSize(width: 4, height: 4)) }!.texture
    }
}
