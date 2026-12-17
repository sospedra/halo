import Foundation
import SwiftUI

/// Corner radii, hit areas, zoom levels and the other sizes of the window.
public enum Metrics {
    /// Concentric corner radii. Capsules are full-round.
    public static let panelRadius: CGFloat = 20
    public static let cardRadius: CGFloat = 14
    public static let controlRadius: CGFloat = 10

    /// The window opens at this size and goes down to the minimum.
    public static let window = CGSize(width: 1280, height: 800)
    public static let minimumWindow = CGSize(width: 960, height: 600)

    /// Every node has a hit area of this diameter or more.
    public static let hitArea: CGFloat = 28
    /// Pan and zoom stay in this range.
    public static let zoomRange: ClosedRange<CGFloat> = 0.25...4
    /// Fit never zooms in past this.
    public static let fitZoomLimit: CGFloat = 1
    /// Fit keeps this margin around the graph, clear of the toolbar capsules.
    public static let fitInsets = (top: CGFloat(76), left: CGFloat(48), bottom: CGFloat(104), right: CGFloat(48))

    /// Caption line 1 shows from this zoom. Small labels hide below it too.
    public static let captionZoom: CGFloat = 0.6
    /// Caption line 3 and subagent names show from this zoom.
    public static let detailZoom: CGFloat = 1.25
    /// Below zoom 1, captions keep this on-screen size.
    public static let captionMinimumScale: CGFloat = 1
    /// Below this zoom the graph draws less: lines inside a project hide, and tiny nodes draw their shape alone.
    public static let farZoom: CGFloat = 0.4
    /// Far out, a node whose radius on screen is under this draws its shape alone.
    public static let tinyRadius: CGFloat = 4

    /// The project filter dims every other project to this.
    public static let filteredOpacity = 0.25
    /// Glass grain opacity on macOS 15.
    public static let glassGrain = 0.04
    public static let hairlineWidth: CGFloat = 0.5
    /// The focus ring: 2 pt in accent at R + 6.
    public static let focusWidth: CGFloat = 2
    public static let focusGap: CGFloat = 6
}

/// The sky: a mesh, a color field under each session, and grain.
public enum SkyMetrics {
    /// A field is a disc of this many R.
    public static let fieldRadius: Double = 5.5
    public static let fieldBlur: Double = 70
    /// At most this many fields draw, largest nodes first.
    public static let maxFields = 24
    /// The grain tile, in pixels, and its opacity.
    public static let grainTile = 256
    public static let grainOpacity = 0.075
    /// The mesh is 4 by 4 points. The inner points sit off the grid.
    public static let meshSize = 4
    public static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.33, 0], [0.67, 0], [1, 0],
        [0, 0.36], [0.27, 0.42], [0.71, 0.28], [1, 0.31],
        [0, 0.64], [0.38, 0.73], [0.62, 0.58], [1, 0.69],
        [0, 1], [0.33, 1], [0.67, 1], [1, 1],
    ]
    /// The mesh draws once into a bitmap of this size, which the window stretches.
    public static let meshBitmap = CGSize(width: 640, height: 400)
    /// Which points of the mesh take sky.tone. The others take sky.base.
    public static let meshToneMask: [Bool] = [
        false, true, false, false,
        true, false, true, false,
        false, true, false, true,
        false, false, true, false,
    ]
}

extension View {
    /// The hit area of a control's label: 28 pt or more each way, all of it clickable (A10).
    public func hitArea() -> some View {
        hitArea(Rectangle())
    }

    /// The hit area of a control's label, clickable within `shape`.
    public func hitArea(_ shape: some Shape) -> some View {
        frame(minWidth: Metrics.hitArea, minHeight: Metrics.hitArea).contentShape(shape)
    }
}
