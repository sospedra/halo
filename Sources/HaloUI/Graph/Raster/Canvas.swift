import HaloKit
import AppKit

/// A bitmap to draw one texture into. Its origin is the center of the image, with y up, as in SpriteKit.
struct Canvas {
    let size: CGSize
    let scale: CGFloat

    /// Draws into a premultiplied sRGB bitmap of `size` points at `scale` pixels per point.
    func image(_ draw: (CGContext) -> Void) -> CGImage? {
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: CGFloat(width) / scale / 2, y: CGFloat(height) / scale / 2)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high
        draw(context)
        return context.makeImage()
    }

    /// A square canvas that holds a circle of `radius` points with `margin` around it.
    static func square(radius: Double, margin: Double, scale: CGFloat) -> Canvas {
        let side = CGFloat(2 * (radius + margin))
        return Canvas(size: CGSize(width: side, height: side), scale: scale)
    }
}

extension CGContext {
    func fillCircle(_ center: CGPoint, _ radius: Double, _ tone: Tone) {
        setFillColor(tone.cgColor)
        fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    func strokeCircle(_ radius: Double, _ width: Double, _ tone: Tone) {
        setStrokeColor(tone.cgColor)
        setLineWidth(width)
        strokeEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
    }

    /// An arc from `start` to `end` radians, clockwise when end is less than start.
    func arcPath(radius: Double, from start: Double, to end: Double) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: .zero, radius: radius, startAngle: start, endAngle: end, clockwise: end < start)
        return path
    }
}

/// A point on a circle around the origin.
func polar(_ radius: Double, _ angle: Double) -> CGPoint {
    CGPoint(x: radius * cos(angle), y: radius * sin(angle))
}

/// A gradient in sRGB from tones and their locations.
func gradient(_ tones: [Tone], _ locations: [CGFloat]) -> CGGradient? {
    CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: tones.map(\.cgColor) as CFArray,
        locations: locations
    )
}
