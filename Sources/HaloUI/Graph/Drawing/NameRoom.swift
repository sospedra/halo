import Foundation

/// Names keep at least their size on screen below zoom 1, as captions do. A curved name grows on a baseline
/// that keeps hugging its ring. Below zoom 1, a name too long for its arc at that size has no room and hides,
/// unless it has the pointer or the focus. VoiceOver and search read the plain name from the World.
enum NameRoom {
    /// The scale names draw at for a zoom: one from zoom 1 up, else the inverse of the zoom rounded up
    /// to an eighth, so a name re-renders at few sizes while the camera moves.
    static func scale(zoom: CGFloat) -> CGFloat {
        let raw = max(Metrics.captionMinimumScale, 1 / max(zoom, Metrics.zoomRange.lowerBound))
        let step = CGFloat(LayoutTuning.scaleStep)
        return (raw / step).rounded(.up) * step
    }

    /// The name of a session shows when it is at its own size, has the pointer or the focus, or fits its arc.
    static func shows(_ line: CaptionLine, radius: Double, scale: CGFloat, attended: Bool) -> Bool {
        scale <= 1 || attended || widths.width(of: line) <= 2 * CurvedName.maxHalfAngle * radius
    }

    /// The width of a line of text as Core Text sets it, measured once.
    static func width(of line: CaptionLine) -> Double { widths.width(of: line) }

    private static let widths = NameWidths()
}

/// Name widths from Core Text, measured once and shared by every drawing, on any thread. A lock guards the cache.
final class NameWidths: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [CaptionLine: Double] = [:]

    func width(of line: CaptionLine) -> Double {
        if let hit = lock.withLock({ cache[line] }) { return hit }
        let width = Double(TextRaster.metrics(line).width)
        lock.withLock {
            if cache.count >= FootprintMaker.limit { cache.removeAll() }
            cache[line] = width
        }
        return width
    }
}
