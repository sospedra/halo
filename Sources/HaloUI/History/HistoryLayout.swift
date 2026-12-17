import Foundation

/// Where the parts of the History screen sit in a window of a size, in points from the top left.
/// At now the old sessions fill the stage. In a replay the graph as it was fills the window behind the chrome,
/// and the camera fits it into the space the chrome leaves.
public struct HistoryLayout: Sendable, Equatable {
    public let size: CGSize

    public init(size: CGSize) {
        self.size = size
    }

    /// The timeline panel along the bottom.
    public var panel: CGRect {
        let height = (size.height * HistoryMetrics.panelShare).rounded()
        let margin = HistoryMetrics.margin
        return CGRect(x: margin, y: size.height - margin - height, width: max(0, size.width - 2 * margin), height: height)
    }

    /// The event list at the top right, above the panel.
    public var list: CGRect {
        let bottom = panel.minY - HistoryMetrics.gap
        let height = min(HistoryMetrics.listHeight, max(0, bottom - HistoryMetrics.listTop))
        let x = size.width - HistoryMetrics.margin - HistoryMetrics.listWidth
        return CGRect(x: x, y: HistoryMetrics.listTop, width: HistoryMetrics.listWidth, height: height)
    }

    /// The old sessions, at now: under the caption, left of the list, above the panel.
    public var stage: CGRect {
        let top = HistoryMetrics.listTop + HistoryMetrics.captionHeight + HistoryMetrics.gap
        let width = list.minX - HistoryMetrics.gap - HistoryMetrics.margin
        return CGRect(x: HistoryMetrics.margin, y: top, width: max(0, width), height: max(0, panel.minY - HistoryMetrics.gap - top))
    }

    /// The space the graph shows in: under the caption, left of the list, above the panel.
    public var graph: CGRect {
        let top = HistoryMetrics.listTop + HistoryMetrics.captionHeight
        return CGRect(x: 0, y: top, width: max(1, list.minX), height: max(1, panel.minY - top))
    }

    /// The camera pose that fits the graph's bounds into the graph space of a scene as large as the window.
    /// A scene point shows at the view center plus its offset from the camera times the zoom, with y up.
    public func pose(fitting bounds: CGRect) -> CameraPose {
        let region = graph.insetBy(dx: HistoryMetrics.graphInset, dy: HistoryMetrics.graphInset)
        let fit = min(region.width / max(bounds.width, 1), region.height / max(bounds.height, 1), Metrics.fitZoomLimit)
        let zoom = CameraPose.clamp(fit)
        let offset = CGPoint(x: region.midX - size.width / 2, y: region.midY - size.height / 2)
        return CameraPose(center: CGPoint(x: bounds.midX - offset.x / zoom, y: bounds.midY + offset.y / zoom), zoom: zoom)
    }
}
