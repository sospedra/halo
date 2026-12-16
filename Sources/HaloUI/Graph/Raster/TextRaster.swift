import HaloKit
import AppKit

/// Text drawn once through Core Text into a bitmap, then cached by its content, style and scale.
enum TextRaster {
    /// The gap between a line of text and its trailing symbol.
    static let symbolGap: CGFloat = 4

    static func attributed(_ line: CaptionLine) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for run in line.runs {
            text.append(NSAttributedString(string: run.text, attributes: [
                .font: line.style.nsFont,
                .foregroundColor: AccessDrawing.drawn(run.tone).nsColor,
                .kern: line.tracking,
            ]))
        }
        return text
    }

    /// The typographic size of one line in points.
    static func measure(_ text: String, style: TextStyle) -> CGSize {
        measure(CTLineCreateWithAttributedString(attributed(CaptionLine([TextRun(text, Tokens.Text.primary)], style))))
    }

    static func measure(_ line: CTLine) -> CGSize {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return CGSize(width: width, height: ascent + descent)
    }

    /// Draws one line centered on the origin of the context.
    static func draw(_ caption: CaptionLine, in context: CGContext) {
        let line = CTLineCreateWithAttributedString(attributed(caption))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.textPosition = CGPoint(x: -width / 2, y: (descent - ascent) / 2)
        CTLineDraw(line, context)
    }

    /// The size in points of the bitmap `image` draws for a line: the text, its symbol and a point of margin.
    static func canvasSize(_ line: CaptionLine) -> CGSize {
        canvasSize(line, measure(CTLineCreateWithAttributedString(attributed(line))), symbol: line.symbol.flatMap { symbolImage($0, line) })
    }

    private static func canvasSize(_ line: CaptionLine, _ size: CGSize, symbol: NSImage?) -> CGSize {
        let symbolWidth = symbol.map { $0.size.width + symbolGap } ?? 0
        return CGSize(width: ceil(size.width + symbolWidth) + 2, height: ceil(size.height) + 2)
    }

    /// The width, ascent and descent of a line as Core Text sets it, tracking included.
    static func metrics(_ line: CaptionLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(line)), &ascent, &descent, nil)
        return (CGFloat(width), ascent, descent)
    }

    /// One caption line as a bitmap, with its size in points.
    static func image(_ line: CaptionLine, scale: CGFloat) -> (CGImage, CGSize)? {
        let ctLine = CTLineCreateWithAttributedString(attributed(line))
        let size = measure(ctLine)
        let symbol = line.symbol.flatMap { symbolImage($0, line) }
        let canvasSize = canvasSize(line, size, symbol: symbol)
        let image = Canvas(size: canvasSize, scale: scale).image { context in
            var descent: CGFloat = 0
            var ascent: CGFloat = 0
            _ = CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil)
            context.textPosition = CGPoint(x: -canvasSize.width / 2 + 1, y: (descent - ascent) / 2)
            CTLineDraw(ctLine, context)
            if let symbol { drawSymbol(symbol, at: -canvasSize.width / 2 + 1 + size.width + symbolGap, in: context) }
        }
        return image.map { ($0, canvasSize) }
    }

    static func symbolImage(_ symbol: CaptionSymbol, _ line: CaptionLine) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: line.style.size * ShapeDetail.symbolScale, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [(line.runs.last?.tone ?? Tokens.Text.secondary).nsColor]))
        return NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }

    static func drawSymbol(_ image: NSImage, at x: CGFloat, in context: CGContext) {
        let size = image.size
        var rect = CGRect(x: x, y: -size.height / 2, width: size.width, height: size.height)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
        context.draw(cgImage, in: rect)
    }
}

/// A name curved under the ring, reading left to right, with each glyph upright toward the center.
struct CurvedName {
    let line: CaptionLine
    /// The baseline radius.
    let radius: Double

    /// The widest arc a name takes on each side of the bottom: a little past the sides of the ring.
    /// A longer name ends in an ellipsis, so it never wraps over the top of a small ring.
    static let maxHalfAngle = 0.58 * Double.pi

    /// The line as it fits the arc: whole, or cut short with an ellipsis.
    static func fitted(_ line: CaptionLine, radius: Double) -> CaptionLine {
        let limit = 2 * maxHalfAngle * radius
        guard Double(TextRaster.metrics(line).width) > limit, let run = line.runs.first else { return line }
        var text = run.text
        var cut = line
        while !text.isEmpty {
            text.removeLast()
            cut.runs = [TextRun(text + "…", run.tone)]
            if Double(TextRaster.metrics(cut).width) <= limit { return cut }
        }
        return cut
    }

    /// The bitmap is a square centered on the node.
    func image(scale: CGFloat) -> (CGImage, CGSize)? {
        let ctLine = CTLineCreateWithAttributedString(TextRaster.attributed(line))
        let side = CGFloat(2 * (radius + 4))
        let size = CGSize(width: side, height: side)
        let image = Canvas(size: size, scale: scale).image { context in draw(ctLine, in: context) }
        return image.map { ($0, size) }
    }

    func draw(_ ctLine: CTLine, in context: CGContext) {
        let width = Double(TextRaster.measure(ctLine).width)
        let runs = CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? []
        for run in runs { draw(run, lineWidth: width, in: context) }
    }

    func draw(_ run: CTRun, lineWidth: Double, in context: CGContext) {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        CTRunGetAdvances(run, CFRange(), &advances)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let font = attributes[NSAttributedString.Key.font] as? NSFont else { return }
        let color = (attributes[NSAttributedString.Key.foregroundColor] as? NSColor)?.cgColor ?? Tokens.Text.primary.cgColor
        context.setFillColor(color)
        for index in 0..<count {
            let middle = Double(positions[index].x + advances[index].width / 2) - lineWidth / 2
            place(Glyph(glyph: glyphs[index], advance: Double(advances[index].width), middle: middle), font: font, in: context)
        }
    }

    struct Glyph {
        let glyph: CGGlyph
        let advance: Double
        let middle: Double
    }

    /// The glyph's center sits on the baseline circle. Its baseline runs along the tangent.
    func place(_ glyph: Glyph, font: NSFont, in context: CGContext) {
        let angle = -Double.pi / 2 + glyph.middle / radius
        let point = polar(radius, angle)
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle + .pi / 2)
        var position = CGPoint(x: -glyph.advance / 2, y: 0)
        var symbol = glyph.glyph
        CTFontDrawGlyphs(font as CTFont, &symbol, &position, 1, context)
        context.restoreGState()
    }
}
