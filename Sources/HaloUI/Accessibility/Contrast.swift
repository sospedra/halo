import Foundation
import HaloKit

/// Contrast as WCAG 2.2 measures it: relative luminance, and the ratio of two luminances.
public enum Contrast {
    /// The relative luminance of an opaque sRGB tone, 0 for black to 1 for white.
    public static func luminance(_ tone: Tone) -> Double {
        0.2126 * linear(tone.red) + 0.7152 * linear(tone.green) + 0.0722 * linear(tone.blue)
    }

    /// The ratio of two luminances, from 1 to 21.
    public static func ratio(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    public static func ratio(_ text: Tone, on background: Tone) -> Double {
        ratio(luminance(text.over(background)), luminance(background))
    }

    static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    /// The brightest the sky gets behind a caption: the brightest color field, lifted by the grain.
    public static let brightestSky: Tone = {
        let fields = Finish.allCases.map(\.tones.skyField) + [Tokens.Sky.tone]
        let lifted = fields.map { field in
            Tone(rgba: SIMD4(min(field.red * AccessibilityMetrics.grainLift, 1), min(field.green * AccessibilityMetrics.grainLift, 1),
                             min(field.blue * AccessibilityMetrics.grainLift, 1), 1))
        }
        return lifted.max { luminance($0) < luminance($1) } ?? Tokens.Sky.tone
    }()

    /// The tone, mixed toward white just enough to keep 4.5:1 against the brightest sky. Most tones already do.
    public static func legible(_ tone: Tone, on sky: Tone = brightestSky) -> Tone {
        var share = 0.0
        var mixed = tone
        while ratio(mixed, on: sky) < AccessibilityMetrics.textContrast, share < 1 {
            share += AccessibilityMetrics.contrastStep
            mixed = tone.mix(Tone.white(tone.alpha), share)
        }
        return mixed
    }
}

extension Tone {
    /// This tone composited over an opaque background.
    func over(_ background: Tone) -> Tone {
        let alpha = self.alpha
        return Tone(rgba: SIMD4(
            red * alpha + background.red * (1 - alpha),
            green * alpha + background.green * (1 - alpha),
            blue * alpha + background.blue * (1 - alpha),
            1
        ))
    }
}
