import AppKit
import SwiftUI

/// One color of the design system, in sRGB with straight alpha. Every color on screen starts as a Tone.
public struct Tone: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    /// A tone from red, green, blue and alpha in 0...1.
    public init(rgba: SIMD4<Double>) {
        red = rgba.x
        green = rgba.y
        blue = rgba.z
        alpha = rgba.w
    }

    /// A tone from a 24-bit hex value, such as 0x4C77B0.
    public init(hex: UInt32, alpha: Double = 1) {
        let channels = SIMD3<Double>(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) / 255
        self.init(rgba: SIMD4(channels, alpha))
    }

    var rgba: SIMD4<Double> { SIMD4(red, green, blue, alpha) }

    /// White at an opacity, such as the 7% of the ring track.
    public static func white(_ alpha: Double) -> Tone { Tone(rgba: SIMD4(1, 1, 1, alpha)) }
    public static let black = Tone(rgba: SIMD4(0, 0, 0, 1))

    /// mix(a, b, t) is a(1 - t) + bt per channel, as the spec defines it.
    public func mix(_ other: Tone, _ t: Double) -> Tone {
        Tone(rgba: rgba * (1 - t) + other.rgba * t)
    }

    public func opacity(_ alpha: Double) -> Tone {
        var next = self
        next.alpha = alpha
        return next
    }

    /// The 24-bit value, rounded per channel. Tests compare tones through it.
    public var hex: UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
