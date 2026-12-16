import Foundation
import Synchronization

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

    private static let widths = NameWidths()
}

/// Name widths from Core Text, measured once and shared by every drawing, on any thread.
final class NameWidths: Sendable {
    private let cache = Mutex<[CaptionLine: Double]>([:])

    func width(of line: CaptionLine) -> Double {
        if let hit = cache.withLock({ $0[line] }) { return hit }
        let width = Double(TextRaster.metrics(line).width)
        cache.withLock { cache in
            if cache.count >= FootprintMaker.limit { cache.removeAll() }
            cache[line] = width
        }
        return width
    }
}
