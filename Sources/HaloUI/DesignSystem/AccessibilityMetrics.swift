import Foundation

/// The measures of § Accessibility: symbols on the state dot, contrast, focus and hit areas.
public enum AccessibilityMetrics {
    /// Text keeps this contrast ratio against the brightest sky behind it.
    public static let textContrast = 4.5
    /// The grain overlay lifts a dark pixel by up to this share, so the brightest sky is a little brighter than its field.
    public static let grainLift = 1.075
    /// A text tone that is too dark on the sky mixes toward white in steps of this share until it reads.
    public static let contrastStep = 0.01

    /// A state dot with a symbol is at least this radius, so the symbol reads.
    public static let symbolDotRadius = 5.0
    /// The symbol fills this share of its dot's diameter.
    public static let symbolScale = 0.62

    /// Increase Contrast draws every line at this many times its width.
    public static let contrastLineWidth = 1.5
}
