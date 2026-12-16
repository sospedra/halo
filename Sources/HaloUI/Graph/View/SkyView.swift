import SwiftUI

/// The back of the window: a 4 by 4 mesh in sky.base and sky.tone. The inner points sit off the grid,
/// so the result is neither linear nor radial. The color fields of the sessions draw above it, in the scene.
public struct SkyView: View {
    public init() {}

    public var body: some View {
        MeshGradient(
            width: SkyMetrics.meshSize,
            height: SkyMetrics.meshSize,
            points: SkyMetrics.meshPoints,
            colors: SkyMetrics.meshToneMask.map { $0 ? Tokens.Sky.tone.color : Tokens.Sky.base.color }
        )
        .ignoresSafeArea()
    }
}

/// One tiled 256 px noise texture over the window at 7.5%. It never animates.
public struct GrainView: View {
    public init() {}

    public var body: some View {
        Image(decorative: Grain.tile, scale: 1)
            .resizable(resizingMode: .tile)
            .opacity(SkyMetrics.grainOpacity)
            .blendMode(.overlay)
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }
}
