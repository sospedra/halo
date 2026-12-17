import SpriteKit

/// Where the camera looks and how close. Zoom 2 shows everything twice as large.
public struct CameraPose: Sendable, Equatable {
    public var center: CGPoint
    public var zoom: CGFloat

    public init(center: CGPoint, zoom: CGFloat) {
        self.center = center
        self.zoom = zoom
    }

    /// The pose that fits `bounds` into a view of `size`, clear of the toolbar capsules, at zoom 1 at most.
    public static func fit(_ bounds: CGRect, in size: CGSize) -> CameraPose {
        let insets = Metrics.fitInsets
        let width = max(1, size.width - insets.left - insets.right)
        let height = max(1, size.height - insets.top - insets.bottom)
        let zoom = min(width / max(bounds.width, 1), height / max(bounds.height, 1), Metrics.fitZoomLimit)
        let clamped = clamp(zoom)
        let shift = CGPoint(x: (insets.right - insets.left) / 2, y: (insets.top - insets.bottom) / 2)
        return CameraPose(center: CGPoint(x: bounds.midX + shift.x / clamped, y: bounds.midY + shift.y / clamped), zoom: clamped)
    }

    /// The pose that shows `bounds` in the middle of `free`, a part of a view of `size` in points from the top left,
    /// at zoom 1 at most.
    public static func fit(_ bounds: CGRect, into free: CGRect, of size: CGSize) -> CameraPose {
        let zoom = clamp(min(free.width / max(bounds.width, 1), free.height / max(bounds.height, 1), Metrics.fitZoomLimit))
        let center = CGPoint(
            x: bounds.midX - (free.midX - size.width / 2) / zoom,
            y: bounds.midY + (free.midY - size.height / 2) / zoom
        )
        return CameraPose(center: center, zoom: zoom)
    }

    public static func clamp(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, Metrics.zoomRange.lowerBound), Metrics.zoomRange.upperBound)
    }

    /// The pose after zooming by `factor` around a point of the scene, which stays under the pointer.
    public func zoomed(by factor: CGFloat, around point: CGPoint) -> CameraPose {
        let next = Self.clamp(zoom * factor)
        let ratio = zoom / next
        let center = CGPoint(x: point.x + (self.center.x - point.x) * ratio, y: point.y + (self.center.y - point.y) * ratio)
        return CameraPose(center: center, zoom: next)
    }

    /// The pose after the sky moves by a distance in view points.
    public func panned(by delta: CGVector) -> CameraPose {
        CameraPose(center: CGPoint(x: center.x - delta.dx / zoom, y: center.y - delta.dy / zoom), zoom: zoom)
    }

    func interpolated(to target: CameraPose, _ t: Double) -> CameraPose {
        let t = CGFloat(t)
        return CameraPose(
            center: CGPoint(x: center.x + (target.center.x - center.x) * t, y: center.y + (target.center.y - center.y) * t),
            zoom: zoom + (target.zoom - zoom) * t
        )
    }
}

/// The scene's camera node, posed and eased.
@MainActor final class CameraRig {
    let node = SKCameraNode()
    private(set) var pose = CameraPose(center: .zero, zoom: 1)

    func set(_ next: CameraPose) {
        pose = next
        node.position = next.center
        node.setScale(1 / next.zoom)
    }
}
