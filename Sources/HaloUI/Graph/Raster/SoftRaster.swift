import HaloKit
import AppKit

/// Blurred discs and state dots.
enum SoftRaster {
    /// A white disc of `radius` points blurred by a gaussian of `blur` points. Sprites tint it.
    /// Soft images hold little detail, so they draw at `scale` pixels per point, often less than one.
    static func blurredDisc(radius: Double, blur: Double, scale: CGFloat) -> CGImage? {
        let reach = radius + 3 * blur
        let pixels = max(4, Int((2 * reach * scale).rounded(.up)))
        var alpha = [UInt8](repeating: 0, count: pixels * pixels)
        let center = Double(pixels) / 2
        let profile = BlurProfile(radius: radius, blur: blur)
        for row in 0..<pixels {
            for column in 0..<pixels {
                let dx = (Double(column) + 0.5 - center) / scale
                let dy = (Double(row) + 0.5 - center) / scale
                alpha[row * pixels + column] = UInt8((profile.value((dx * dx + dy * dy).squareRoot()) * 255).rounded())
            }
        }
        return whiteImage(alpha: alpha, side: pixels)
    }

    /// A white image whose alpha is the given mask, premultiplied.
    static func whiteImage(alpha: [UInt8], side: Int) -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        for (index, value) in alpha.enumerated() {
            rgba[index * 4] = value
            rgba[index * 4 + 1] = value
            rgba[index * 4 + 2] = value
            rgba[index * 4 + 3] = value
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// A flat dot in one tone.
    static func dot(radius: Double, tone: Tone, scale: CGFloat) -> CGImage? {
        Canvas.square(radius: radius, margin: 1, scale: scale).image { context in
            context.fillCircle(.zero, radius, tone)
        }
    }

    /// The working dot: the spectrum, turned once every 4 s by its sprite.
    static func spectrumDot(radius: Double, scale: CGFloat) -> CGImage? {
        Canvas.square(radius: radius, margin: 1, scale: scale).image { context in
            context.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            context.clip()
            spectrum(context)
        }
    }

    /// The soft copy behind the working dot: the spectrum fading out from its center.
    static func softSpectrum(radius: Double, scale: CGFloat) -> CGImage? {
        let mask = blurredDisc(radius: radius * 0.45, blur: radius * 0.3, scale: scale)
        let canvas = Canvas(size: CGSize(width: 2 * radius * 1.6, height: 2 * radius * 1.6), scale: scale)
        return canvas.image { context in
            guard let mask else { return }
            let side = Double(mask.width) / scale
            context.clip(to: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), mask: grayMask(mask) ?? mask)
            spectrum(context)
        }
    }

    static func spectrum(_ context: CGContext) {
        let stops = Tokens.State.working + [Tokens.State.working[0]]
        let locations = (0..<stops.count).map { CGFloat($0) / CGFloat(stops.count - 1) }
        if let ramp = gradient(stops, locations) {
            CGContextDrawConicGradient(context, ramp, .zero, 0)
        }
    }

    /// The alpha of an image as a gray mask, white where it is opaque.
    static func grayMask(_ image: CGImage) -> CGImage? {
        let side = image.width
        guard let context = CGContext(
            data: nil, width: side, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: image.height))
        return context.makeImage()
    }
}

/// The alpha of a disc of radius r blurred by a gaussian of sigma s, at a distance from its center.
struct BlurProfile {
    let radius: Double
    let blur: Double

    func value(_ distance: Double) -> Double {
        guard blur > 0 else { return distance <= radius ? 1 : 0 }
        return 0.5 * erfc((distance - radius) / (blur * 2.0.squareRoot()))
    }
}
