import HaloKit
import SpriteKit

/// A texture and the size in points its sprite takes.
struct Sized {
    let texture: SKTexture
    let size: CGSize
}

/// Every texture of the graph, made once and shared by all sprites with the same key,
/// so SpriteKit can batch each kind into few draw calls.
@MainActor final class TextureStore {
    /// Pixels per point of crisp textures: the screen scale.
    var scale: CGFloat {
        didSet { if scale != oldValue { cache.removeAll() } }
    }
    /// Soft textures hold little detail, so they draw at a fraction of the scale.
    static let softScale: CGFloat = 0.5
    static let fieldScale: CGFloat = 0.125
    static let limit = 4_096

    private var cache: [AnyHashable: Sized] = [:]

    init(scale: CGFloat) { self.scale = scale }

    private func cached(_ key: AnyHashable, _ make: () -> Sized?) -> Sized? {
        if let hit = cache[key] { return hit }
        guard let made = make() else { return nil }
        if cache.count >= Self.limit { cache.removeAll() }
        cache[key] = made
        return made
    }

    private func sized(_ image: CGImage?, _ size: CGSize) -> Sized? {
        guard let image else { return nil }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .linear
        return Sized(texture: texture, size: size)
    }

    private func sized(_ image: CGImage?, scale: CGFloat) -> Sized? {
        guard let image else { return nil }
        return sized(image, CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }

    func sessionBody(_ drawing: NodeDrawing) -> Sized? {
        let key = SessionBodyKey(drawing, scale: scale)
        return cached(key) { sized(SessionRaster.body(key), scale: scale) }
    }

    func shape(_ drawing: NodeDrawing) -> Sized? {
        let key = ShapeKey(drawing, scale: scale)
        return cached(key) { sized(ShapeRaster.image(key), scale: scale) }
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
        let key = ["dot", Int((radius * 4).rounded()), tone] as [AnyHashable]
        return cached(key) { sized(SoftRaster.dot(radius: radius, tone: tone, scale: scale), scale: scale) }
    }

    func spectrum(radius: Double) -> Sized? {
        let key = ["spectrum", Int((radius * 4).rounded())] as [AnyHashable]
        return cached(key) { sized(SoftRaster.spectrumDot(radius: radius, scale: scale), scale: scale) }
    }

    func softSpectrum(radius: Double) -> Sized? {
        let key = ["softSpectrum", Int((radius * 4).rounded())] as [AnyHashable]
        return cached(key) { sized(SoftRaster.softSpectrum(radius: radius, scale: scale), scale: scale) }
    }

    func caption(_ line: CaptionLine) -> Sized? {
        let key = ["caption", line] as [AnyHashable]
        return cached(key) {
            guard let (image, size) = TextRaster.image(line, scale: scale) else { return nil }
            return sized(image, size)
        }
    }

    func curvedName(_ line: CaptionLine, radius: Double) -> Sized? {
        let key = ["name", line, Int((radius * 2).rounded())] as [AnyHashable]
        return cached(key) {
            guard let (image, size) = CurvedName(line: CurvedName.fitted(line, radius: radius), radius: radius).image(scale: scale) else { return nil }
            return sized(image, size)
        }
    }

    func arrow(tone: Tone) -> Sized? {
        let key = ["arrow", tone] as [AnyHashable]
        return cached(key) { sized(ArrowRaster.image(tone: tone, scale: scale), scale: scale) }
    }

    func badge() -> Sized? {
        cached("badge") { sized(BadgeRaster.image(scale: scale), scale: scale) }
    }

    /// A small white square. Lines and bars stretch it.
    func plain() -> SKTexture {
        cached("plain") { sized(SoftRaster.whiteImage(alpha: Array(repeating: 255, count: 16), side: 4), CGSize(width: 4, height: 4)) }!.texture
    }
}
