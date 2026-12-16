import AppKit

/// The grain texture: one 256 px tile of gray noise. It is the same on every launch and never animates.
public enum Grain {
    public static let tile: CGImage = makeTile(size: SkyMetrics.grainTile)

    /// A tile of uniform noise from a fixed seed.
    static func makeTile(size: Int) -> CGImage {
        var generator = SplitMix(seed: 0x4841_4C4F)
        var pixels = [UInt8](repeating: 0, count: size * size)
        for index in pixels.indices {
            pixels[index] = UInt8(truncatingIfNeeded: generator.next() >> 56)
        }
        return grayImage(pixels, size: size)
    }

    private static func grayImage(_ pixels: [UInt8], size: Int) -> CGImage {
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }
}

/// A small fixed-seed random generator, so the grain is the same everywhere.
struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
