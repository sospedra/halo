import Foundation
import HaloKit

/// The room a node keeps in still motion: its shape, and one block under it for its name and captions.
/// The block is as wide and as tall as the text may get at any zoom that shows it, so a caption that changes
/// moves nothing. Text that needs more room than its block is cut short with an ellipsis.
enum StillSlot {
    /// The text block of a session, and the widest block of an owned thing, in scene points at text size 1.
    static let sessionText: CGFloat = 180
    static let ownedText: CGFloat = 130
    /// A session's radius rounds up to this step, so its slot grows a few times in its life, not with every token.
    static let radiusStep = 8.0
    /// Captions keep their size on screen down to this zoom, so their lines reserve the height they have there.
    static var lineScale: CGFloat { 1 / Metrics.captionZoom }
    /// A name keeps its size on screen down to this zoom. Further out it hides, unless it has the pointer or the focus.
    static var nameScale: CGFloat { 1 / Metrics.farZoom }
    /// A project label keeps its size on screen at every zoom, so it reserves the room it takes furthest out.
    static var labelScale: CGFloat { 1 / Metrics.zoomRange.lowerBound }
    /// A line of text takes this many times its point size.
    static let lineHeight: CGFloat = 1.35
    /// A name cut to less than this share of its width hides instead.
    static let nameShare = 0.5

    /// The slot of a node that draws as `drawing`.
    static func footprint(_ node: Node, _ drawing: NodeDrawing, _ options: GraphOptions) -> Footprint {
        let isSession = node.kind == .session || node.kind == .teammate
        var shape = drawing
        if isSession { shape.radius = (drawing.radius / radiusStep).rounded(.up) * radiusStep }
        var footprint = Footprint(body: body(shape, options, isSession: isSession))
        let size = isSession ? sessionBlock(shape, options) : ownedBlock(node, drawing, options)
        let hugsRing = isSession && options.curvedNames
        let top = hugsRing ? footprint.body.minY - NodeText.gap : -(CGFloat(drawing.radius) + NodeText.gap)
        footprint.captions = CGRect(x: -size.width / 2, y: top - size.height, width: size.width, height: size.height)
        return footprint
    }

    /// The shape, with the ring a curved name takes around a session.
    private static func body(_ shape: NodeDrawing, _ options: GraphOptions, isSession: Bool) -> CGRect {
        let body = Footprint.body(of: shape)
        guard isSession, options.curvedNames else { return body }
        let geometry = SessionGeometry(ringRadius: shape.radius)
        let half = CGFloat(geometry.nameRadius + geometry.nameSize * 0.3)
        return body.union(CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half))
    }

    /// A straight name over its caption lines: the state, and the details when they always show. Closer than
    /// zoom 1.25 the branch joins them at its own size, which fits the room the first line keeps for zoom 0.6.
    /// A dormant session draws its name alone. Further out, the name alone may take more height than all of it.
    private static func sessionBlock(_ shape: NodeDrawing, _ options: GraphOptions) -> CGSize {
        let line = TypeScale.caption * lineHeight * options.textSize
        let name = options.curvedNames ? 0 : CGFloat(SessionGeometry(ringRadius: shape.radius).nameSize) * lineHeight * options.textSize
        let lines: CGFloat = shape.shape == .dormant ? 0 : options.secondLine == .always ? 2 : 1
        let height = max(name * nameScale, (name + lines * line) * lineScale) + CGFloat(radiusStep)
        return CGSize(width: sessionText * options.textSize, height: height)
    }

    /// One line: the name of the thing, and the reason a failed process shows, as wide as it draws at zoom 0.6
    /// and no wider than the widest block. Only a longer name is ever cut.
    private static func ownedBlock(_ node: Node, _ drawing: NodeDrawing, _ options: GraphOptions) -> CGSize {
        let style = TextStyle.mono(TypeScale.caption, .regular).scaled(options.textSize)
        let reason = drawing.shape == .process && drawing.badge ? Captions.separator + "exit 000" : ""
        let natural = CGFloat(NameRoom.width(of: CaptionLine([TextRun(node.name + reason, Tokens.Text.secondary)], style)))
        let width = min(max(natural * lineScale, Metrics.hitArea), ownedText * options.textSize)
        return CGSize(width: width, height: TypeScale.caption * lineHeight * options.textSize * lineScale)
    }

    // MARK: - Text that fits

    /// Cuts the name and the captions of a drawing to its slot. A node with the pointer or the focus keeps all its text.
    static func fit(_ drawing: inout NodeDrawing, _ node: Node, _ context: DrawingContext) {
        guard context.options.motion == .still, !context.attends(node.id), !drawing.isGone else { return }
        let slot = footprint(node, drawing, context.options)
        guard let block = slot.captions else { return }
        let captionScale = max(Metrics.captionMinimumScale, 1 / context.zoom)
        drawing.captions = drawing.captions.map { Captions.cut($0, to: block.width / captionScale) }
        guard drawing.nameRadius == nil, let name = drawing.name else { return }
        drawing.name = fitted(name, into: block.width, zoom: context.zoom)
    }

    /// A straight name at its size on screen: whole, cut short, or hidden when too little of it fits.
    private static func fitted(_ name: CaptionLine, into width: CGFloat, zoom: CGFloat) -> CaptionLine? {
        guard NameRoom.scale(zoom: zoom) <= nameScale else { return nil }
        let natural = NameRoom.width(of: name)
        guard natural > Double(width) else { return name }
        return Double(width) >= natural * nameShare ? Captions.cut(name, to: width) : nil
    }
}

extension Captions {
    /// The line cut to a width with an ellipsis. A line that ends in a time, after the separator, keeps the time.
    /// A line of several words, such as a tool and its path, keeps its first word and its end: the file name.
    static func cut(_ line: CaptionLine, to width: CGFloat) -> CaptionLine {
        guard NameRoom.width(of: line) > Double(width), let run = line.runs.first else { return line }
        let parts = run.text.components(separatedBy: separator)
        let tail = parts.count > 1 ? separator + (parts.last ?? "") : ""
        let head = parts.count > 1 ? parts.dropLast().joined(separator: separator) : run.text
        let short = { (kept: Int) in line.replacingFirst(shortened(head, to: kept) + tail) }
        var fits = 0
        var over = head.count
        while fits + 1 < over {
            let middle = (fits + over) / 2
            if NameRoom.width(of: short(middle)) <= Double(width) { fits = middle } else { over = middle }
        }
        return short(fits)
    }

    /// The text with `kept` of its characters and an ellipsis: its start, or its first word and its end.
    static func shortened(_ text: String, to kept: Int) -> String {
        guard kept < text.count else { return text }
        guard let space = text.firstIndex(of: " ") else { return text.prefix(kept) + "…" }
        let first = text[...space]
        return first + "…" + text.suffix(max(0, kept - first.count))
    }
}

extension CaptionLine {
    /// The same line with other text in its first run.
    func replacingFirst(_ text: String) -> CaptionLine {
        var next = self
        guard let first = runs.first else { return self }
        next.runs[0] = TextRun(text, first.tone)
        return next
    }
}
