import Foundation
import HaloKit

/// The window's chrome over the graph, which a fit leaves clear: the top row of capsules, the banners under it,
/// the usage capsule at the bottom left and the inspector on the right. Frames are in view points from the top left.
public struct GraphChrome: Sendable, Equatable {
    /// The width the open inspector covers on the right, with its margins. Zero while it is closed.
    public var inspector: CGFloat
    /// The banners under the top row: the read-only banner, or one per setup change someone removed by hand.
    public var banners: Int

    public init(inspector: CGFloat = 0, banners: Int = 0) {
        self.inspector = inspector
        self.banners = banners
    }

    /// The banners the window shows: one per removed setup change, else the read-only banner while hooks are off.
    public static func banners(link: WorldFacts.Link, removed: Int) -> Int {
        if removed > 0 { return removed }
        return link == .hookless ? 1 : 0
    }

    /// The bottom of the top row of capsules.
    public static var topRow: CGFloat { ToolbarMetrics.margin + ToolbarMetrics.height }

    /// The bottom of the last banner, or of the top row when no banner shows.
    public var top: CGFloat {
        guard banners > 0 else { return Self.topRow }
        let rows = CGFloat(banners)
        return ToolbarMetrics.bannerTop + rows * ToolbarMetrics.height + (rows - 1) * ToolbarMetrics.spacing
    }

    /// The space a fit fills: the window's fit insets, with the same gap under the last banner as under the top row,
    /// and left of the inspector.
    public func free(in size: CGSize) -> CGRect {
        let insets = Metrics.fitInsets
        let gap = insets.top - Self.topRow
        let minY = max(insets.top, top + gap)
        let maxX = size.width - inspector - insets.right
        let maxY = size.height - insets.bottom
        return CGRect(x: insets.left, y: minY, width: max(1, maxX - insets.left), height: max(1, maxY - minY))
    }

    /// The bands the top row, the banners and the inspector cover. The usage capsule sits in the bottom inset.
    public func frames(in size: CGSize) -> [CGRect] {
        var frames = [CGRect(x: 0, y: 0, width: size.width, height: top)]
        if inspector > 0 { frames.append(CGRect(x: size.width - inspector, y: 0, width: inspector, height: size.height)) }
        return frames
    }
}
