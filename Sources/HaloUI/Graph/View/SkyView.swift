import SwiftUI

/// The back of the window: a 4 by 4 mesh in sky.base and sky.tone. The inner points sit off the grid,
/// so the result is neither linear nor radial. The color fields of the sessions draw above it, in the scene.
/// Reduce Transparency, Increase Contrast and the plain Background draw it flat in sky.base.
/// The mesh never changes, so it draws once into a small bitmap that the window stretches: a live mesh keeps
/// a surface the size of the window, 22 MB on a 14-inch screen.
public struct SkyView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private let look: SkyLook

    public init(look: SkyLook = SkyLook()) { self.look = look }

    public var body: some View {
        if reduceTransparency || contrast == .increased || look.plain {
            Tokens.Sky.base.color.ignoresSafeArea()
        } else {
            mesh
        }
    }

    @ViewBuilder private var mesh: some View {
        if let bitmap = SkyBitmap.mesh {
            Image(decorative: bitmap, scale: 1).resizable().interpolation(.high).ignoresSafeArea()
        } else {
            SkyBitmap.gradient.ignoresSafeArea()
        }
    }
}

/// The mesh of the sky as one bitmap. The mesh is smooth, so a bitmap far smaller than the window holds it.
@MainActor enum SkyBitmap {
    static var gradient: MeshGradient {
        MeshGradient(
            width: SkyMetrics.meshSize,
            height: SkyMetrics.meshSize,
            points: SkyMetrics.meshPoints,
            colors: SkyMetrics.meshToneMask.map { $0 ? Tokens.Sky.tone.color : Tokens.Sky.base.color }
        )
    }

    static let mesh: CGImage? = {
        let renderer = ImageRenderer(content: gradient.frame(width: SkyMetrics.meshBitmap.width, height: SkyMetrics.meshBitmap.height))
        renderer.scale = 1
        return renderer.cgImage
    }()
}

/// One tiled 256 px noise texture over the window, at 7.5% by default and at the Grain setting.
/// It never animates. Reduce Transparency removes it.
public struct GrainView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let look: SkyLook

    public init(look: SkyLook = SkyLook()) { self.look = look }

    public var body: some View {
        Image(decorative: Grain.tile, scale: 1)
            .resizable(resizingMode: .tile)
            .opacity(reduceTransparency ? 0 : look.grain)
            .blendMode(.overlay)
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }
}
