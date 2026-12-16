import SwiftUI

extension View {
    /// Draws a floating surface: a toolbar capsule, the inspector, a card, an overlay or the History timeline.
    /// macOS 26 draws Liquid Glass. macOS 15 draws the standard blur with the glass tint, the hairline and grain.
    /// Reduce Transparency draws an opaque surface with the hairline.
    public func haloGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(HaloGlass(shape: shape))
    }
}

/// Groups glass surfaces that sit together, so macOS 26 blends them as one.
public struct HaloGlassGroup<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer { content }
        } else {
            content
        }
    }
}

/// The three ways a glass surface draws.
public enum GlassDrawing: Sendable, Equatable {
    case liquid, blur, opaque

    /// The drawing for this system and setting. Increase Contrast draws glass opaque too.
    public static func current(reduceTransparency: Bool, increaseContrast: Bool = false) -> GlassDrawing {
        if reduceTransparency || increaseContrast { return .opaque }
        if #available(macOS 26, *) { return .liquid }
        return .blur
    }
}

struct HaloGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        switch GlassDrawing.current(reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased) {
        case .opaque: content.background(opaque)
        case .blur: content.background(blur)
        case .liquid: liquid(content)
        }
    }

    private var hairline: some View {
        shape.strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth)
    }

    private var opaque: some View {
        shape.fill(Tokens.Glass.opaque.color).overlay(hairline)
    }

    private var blur: some View {
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(Tokens.Glass.tint.color)
            Image(decorative: Grain.tile, scale: 1)
                .resizable(resizingMode: .tile)
                .opacity(Metrics.glassGrain)
                .clipShape(shape)
            hairline
        }
    }

    @ViewBuilder
    private func liquid(_ content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(Tokens.Glass.tint.color), in: shape)
        } else {
            content.background(blur)
        }
    }
}
