import AppKit
import SwiftUI

/// One color of the design system, in sRGB with straight alpha. Every color on screen starts as a Tone.
public struct Tone: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// A tone from a 24-bit hex value, such as 0x4C77B0.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// White at an opacity, such as the 7% of the ring track.
    public static func white(_ alpha: Double) -> Tone { Tone(red: 1, green: 1, blue: 1, alpha: alpha) }
    public static let black = Tone(red: 0, green: 0, blue: 0)

    /// mix(a, b, t) is a(1 - t) + bt per channel, as the spec defines it.
    public func mix(_ other: Tone, _ t: Double) -> Tone {
        Tone(
            red: red * (1 - t) + other.red * t,
            green: green * (1 - t) + other.green * t,
            blue: blue * (1 - t) + other.blue * t,
            alpha: alpha * (1 - t) + other.alpha * t
        )
    }

    public func opacity(_ alpha: Double) -> Tone { Tone(red: red, green: green, blue: blue, alpha: alpha) }

    /// The 24-bit value, rounded per channel. Tests compare tones through it.
    public var hex: UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
