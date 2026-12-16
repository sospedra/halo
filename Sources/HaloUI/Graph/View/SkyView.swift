import SwiftUI

/// The back of the window: a 4 by 4 mesh in sky.base and sky.tone. The inner points sit off the grid,
/// so the result is neither linear nor radial. The color fields of the sessions draw above it, in the scene.
/// Reduce Transparency, Increase Contrast and the plain Background draw it flat in sky.base.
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

    private var mesh: some View {
        MeshGradient(
            width: SkyMetrics.meshSize,
            height: SkyMetrics.meshSize,
            points: SkyMetrics.meshPoints,
            colors: SkyMetrics.meshToneMask.map { $0 ? Tokens.Sky.tone.color : Tokens.Sky.base.color }
        )
        .ignoresSafeArea()
    }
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
