import AppKit
import SwiftUI

/// SF Pro at 11, 13, 15 and 20 pt. SF Mono with tabular digits for commands, paths, ports and numbers.
public enum TypeScale {
    public static let caption: CGFloat = 11
    public static let body: CGFloat = 13
    public static let title: CGFloat = 15
    public static let headline: CGFloat = 20
    /// No text is smaller than this.
    public static let minimum: CGFloat = 11
    /// text.tertiary is never smaller than this.
    public static let tertiaryMinimum: CGFloat = 13

    /// The Text size setting scales all text by one of these.
    public static let textSizes: [CGFloat] = [1.0, 1.15, 1.3]

    /// Session names: semibold, size 0.34R held between 11 and 14 pt, tracking 0.06 em.
    public static let nameRatio: CGFloat = 0.34
    public static let nameRange: ClosedRange<CGFloat> = 11...14
    public static let nameTracking: CGFloat = 0.06

    /// Project labels: 11 pt, semibold, capitals, tracking 1.2 pt.
    public static let projectTracking: CGFloat = 1.2
    /// Space between two caption lines.
    public static let captionLeading: CGFloat = 3
}

/// The weight and family of one run of text.
public enum TextStyle: Sendable, Hashable {
    case ui(CGFloat, NSFont.Weight)
    case mono(CGFloat, NSFont.Weight)

    public var size: CGFloat {
        switch self {
        case .ui(let size, _), .mono(let size, _): size
        }
    }

    /// The AppKit font. Mono digits are tabular by nature.
    public var nsFont: NSFont {
        switch self {
        case .ui(let size, let weight): .systemFont(ofSize: size, weight: weight)
        case .mono(let size, let weight): .monospacedSystemFont(ofSize: size, weight: weight)
        }
    }

    public var font: Font {
        switch self {
        case .ui(let size, let weight): .system(size: size, weight: Font.Weight(weight))
        case .mono(let size, let weight): .system(size: size, weight: Font.Weight(weight), design: .monospaced).monospacedDigit()
        }
    }

    /// The same style at a text size factor.
    public func scaled(_ factor: CGFloat) -> TextStyle {
        switch self {
        case .ui(let size, let weight): .ui(size * factor, weight)
        case .mono(let size, let weight): .mono(size * factor, weight)
        }
    }
}

extension Font.Weight {
    init(_ weight: NSFont.Weight) {
        switch weight {
        case .semibold: self = .semibold
        case .bold: self = .bold
        case .medium: self = .medium
        default: self = .regular
        }
    }
}

extension EnvironmentValues {
    /// The Text size setting: 1.0, 1.15 or 1.3. Panels that set their fonts through `haloFont` scale by it.
    @Entry public var haloTextSize: CGFloat = 1
}

extension View {
    /// A font of the design system, scaled by the Text size setting of the environment.
    public func haloFont(_ style: TextStyle) -> some View {
        modifier(HaloFont(style: style))
    }
}

struct HaloFont: ViewModifier {
    let style: TextStyle
    @Environment(\.haloTextSize) private var size

    func body(content: Content) -> some View {
        content.font(style.scaled(size).font)
    }
}
