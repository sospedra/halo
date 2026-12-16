import Foundation
import HaloKit

/// What a line draws. A pure function of the edge, its look and the context builds it.
public struct LineDrawing: Sendable, Hashable {
    public enum Pattern: Sendable, Hashable { case solid, dotted, dashed }

    public var kind: EdgeKind
    /// The color at the sender's end and at the receiver's end.
    public var start: Tone
    public var end: Tone
    public var width: Double
    public var opacity: Double
    public var pattern = Pattern.solid
    /// How far the middle of the line bows out, as a share of its length.
    public var bow = 0.0
    public var arrow = false
    public var note: String?
    /// A failed delivery: a round badge with an exclamation mark at the middle.
    public var badge = false

    public init(kind: EdgeKind, tone: Tone, volume: Int) {
        self.kind = kind
        start = tone
        end = tone
        width = LineMetrics.width(volume: volume)
        opacity = LineMetrics.opacity(volume: volume)
    }

    /// The drawing of any edge.
    public static func make(_ edge: Edge, _ look: LineLook, in context: DrawingContext) -> LineDrawing {
        var drawing = base(edge, context)
        if !context.options.lineWeight, edge.kind != .becomes { drawing.width = LineMetrics.width(volume: 0) }
        if look == .refused || look == .undelivered { drawing.fail() }
        if context.dims(edge) { drawing.opacity *= Metrics.filteredOpacity }
        AccessDrawing.decorate(&drawing, options: context.options)
        return drawing
    }

    static func base(_ edge: Edge, _ context: DrawingContext) -> LineDrawing {
        switch edge.kind {
        case .owns:
            let tone = context.ownerTones(of: edge.from)?.mutedLight ?? Tokens.Text.secondary
            return LineDrawing(kind: .owns, tone: tone, volume: edge.volume)
        case .uses:
            var drawing = LineDrawing(kind: .uses, tone: Tokens.Line.uses, volume: edge.volume)
            drawing.pattern = .dotted
            return drawing
        case .talks:
            return talks(edge, context)
        case .becomes:
            var drawing = LineDrawing(kind: .becomes, tone: Tokens.Line.becomes, volume: edge.volume)
            drawing.pattern = .dashed
            drawing.width = LineMetrics.failedWidth
            drawing.arrow = true
            drawing.note = edge.note
            return drawing
        }
    }

    static func talks(_ edge: Edge, _ context: DrawingContext) -> LineDrawing {
        var drawing = LineDrawing(kind: .talks, tone: light(edge.from, context), volume: edge.volume)
        drawing.end = light(edge.to, context)
        drawing.bow = LineMetrics.talkBow
        return drawing
    }

    static func light(_ id: NodeID, _ context: DrawingContext) -> Tone {
        guard let node = context.world.nodes[id] else { return Tokens.Text.secondary }
        return context.tones(of: node)?.light ?? Tokens.Text.secondary
    }

    /// In refused and undelivered the line turns state.error, thin and dashed, with a badge.
    mutating func fail() {
        start = Tokens.State.error
        end = Tokens.State.error
        width = LineMetrics.failedWidth
        opacity = LineMetrics.failedOpacity
        pattern = .dashed
        badge = true
    }
}
