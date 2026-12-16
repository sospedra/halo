import HaloKit
import AppKit

/// What the bitmap of a small shape depends on.
struct ShapeKey: Hashable {
    var shape: NodeDrawing.Shape
    var light: Tone
    var deep: Tone
    /// The radius in half points.
    var halfPoints: Int
    var percent: Int
    var inside: String?
    var edge: Tone?
    var fresh: Bool
    var portOpen: Bool
    var scale: CGFloat

    init(_ drawing: NodeDrawing, scale: CGFloat) {
        let tones = drawing.tones ?? NodeRaster.fallback
        shape = drawing.shape
        light = tones.light
        deep = tones.deep
        halfPoints = Int((drawing.radius * 2).rounded())
        percent = Int(((drawing.context ?? 0) * 100).rounded())
        inside = drawing.inside
        edge = drawing.edge
        fresh = drawing.fresh
        portOpen = drawing.portOpen
        self.scale = scale
    }

    var radius: Double { Double(halfPoints) / 2 }
    var tones: FinishTones { FinishTones.pair(light, deep) }
}

/// Draws the subagent, the squircles, the hexagon and the paper card.
enum ShapeRaster {
    /// The canvas leaves room for broadcast arcs, badges and the fresh glow.
    static let margin = 8.0

    static func image(_ key: ShapeKey) -> CGImage? {
        let canvas = Canvas(size: size(key), scale: key.scale)
        return canvas.image { context in
            switch key.shape {
            case .subagent: subagent(context, key)
            case .hexagon: hexagon(context, key)
            case .paper: paper(context, key)
            default: squircle(context, key)
            }
        }
    }

    static func size(_ key: ShapeKey) -> CGSize {
        let width = key.shape == .listening ? ShapeRaster.listeningWidth(key.inside) : 2 * key.radius
        return CGSize(width: width + 2 * margin, height: 2 * key.radius + 2 * margin)
    }

    /// A squircle that listens grows wide enough for its port in 11 pt bold mono.
    static func listeningWidth(_ port: String?) -> Double {
        let text = TextRaster.measure(port ?? "", style: .mono(TypeScale.caption, .bold))
        return max(ShapeMetrics.listeningSide, Double(text.width) + 8)
    }

    static func subagent(_ context: CGContext, _ key: ShapeKey) {
        let radius = key.radius
        NodeRaster.disc(context, radius: radius, tones: key.tones, opacity: 1)
        let ring = radius + ShapeMetrics.subagentRingGap
        context.strokeCircle(ring, ShapeMetrics.subagentRingWidth, Tokens.Node.track)
        guard key.percent > 0 else { return }
        let start = Double.pi / 2
        let path = context.arcPath(radius: ring, from: start, to: start - 2 * .pi * Double(key.percent) / 100)
        context.addPath(path)
        context.setStrokeColor(key.light.opacity(0.7).cgColor)
        context.setLineWidth(ShapeMetrics.subagentRingWidth)
        context.setLineCap(.round)
        context.strokePath()
    }

    static func squircle(_ context: CGContext, _ key: ShapeKey) {
        let height = 2 * key.radius
        let width = key.shape == .listening ? listeningWidth(key.inside) : height
        let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        let corner = ShapeMetrics.squircleCorner * height
        let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        fill(context, path, key.tones, height)
        context.addPath(path)
        context.setStrokeColor(Tokens.Node.innerEdge.cgColor)
        context.setLineWidth(ShapeMetrics.innerEdgeWidth)
        context.strokePath()
        guard key.shape == .listening else { return }
        broadcast(context, rect)
        if let port = key.inside { TextRaster.draw(port, style: .mono(TypeScale.caption, .bold), tone: Tokens.Text.primary, in: context) }
        if key.portOpen { context.fillCircle(CGPoint(x: rect.minX + 1, y: rect.maxY - 1), ShapeMetrics.portDotRadius, Tokens.State.portOpen) }
    }

    /// A vertical gradient of the muted pair inside a path.
    static func fill(_ context: CGContext, _ path: CGPath, _ tones: FinishTones, _ height: Double) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        if let fill = gradient([tones.light.mix(tones.deep, 0.35), tones.deep], [0, 1]) {
            context.drawLinearGradient(fill, start: CGPoint(x: 0, y: height / 2), end: CGPoint(x: 0, y: -height / 2), options: [])
        }
        context.restoreGState()
    }

    /// Two broadcast arcs at the top right.
    static func broadcast(_ context: CGContext, _ rect: CGRect) {
        let center = CGPoint(x: rect.maxX - 3, y: rect.maxY - 3)
        context.setStrokeColor(Tokens.Text.secondary.cgColor)
        context.setLineWidth(1)
        context.setLineCap(.round)
        for radius in [5.0, 8.5] {
            context.addArc(center: center, radius: radius, startAngle: 0.05 * .pi, endAngle: 0.45 * .pi, clockwise: false)
            context.strokePath()
        }
    }

    static func hexagon(_ context: CGContext, _ key: ShapeKey) {
        let path = CGMutablePath()
        let corners = (0..<6).map { polar(key.radius, Double($0) * .pi / 3) }
        path.addLines(between: corners)
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(Tokens.Node.connectionFill.cgColor)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor((key.edge ?? Tokens.Node.connectionEdge).cgColor)
        context.setLineWidth(ShapeMetrics.hexagonEdge)
        context.strokePath()
        if let count = key.inside { TextRaster.draw(count, style: .mono(TypeScale.caption, .semibold), tone: Tokens.Text.primary, in: context) }
    }

    /// A paper card with a folded corner and a few printed lines.
    static func paper(_ context: CGContext, _ key: ShapeKey) {
        let size = ShapeMetrics.paper
        let fold = ShapeMetrics.paperFold
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let sheet = CGMutablePath()
        sheet.addLines(between: [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY - fold), CGPoint(x: rect.maxX - fold, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ])
        sheet.closeSubpath()
        if key.fresh { context.setShadow(offset: .zero, blur: 6, color: Tokens.Text.primary.opacity(0.8).cgColor) }
        context.addPath(sheet)
        context.setFillColor(Tokens.Node.paper.cgColor)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        foldAndLines(context, rect, fold)
    }

    static func foldAndLines(_ context: CGContext, _ rect: CGRect, _ fold: Double) {
        context.addLines(between: [
            CGPoint(x: rect.maxX - fold, y: rect.maxY), CGPoint(x: rect.maxX - fold, y: rect.maxY - fold),
            CGPoint(x: rect.maxX, y: rect.maxY - fold),
        ])
        context.closePath()
        context.setFillColor(Tokens.Node.paperFold.cgColor)
        context.fillPath()
        context.setFillColor(Tokens.Node.paperInk.cgColor)
        for row in 0..<4 {
            let width = row == 3 ? rect.width * 0.4 : rect.width * 0.6
            context.fill(CGRect(x: rect.minX + 4, y: rect.maxY - 12 - Double(row) * 4, width: width, height: 1.2))
        }
    }
}

/// The round red badge with an exclamation mark, drawn as a shape so it needs no small text.
enum BadgeRaster {
    static func image(scale: CGFloat) -> CGImage? {
        let radius = ShapeMetrics.badgeRadius
        return Canvas.square(radius: radius, margin: 1, scale: scale).image { context in
            context.fillCircle(.zero, radius, Tokens.State.error)
            context.setFillColor(Tokens.Text.primary.cgColor)
            let bar = CGRect(x: -radius * 0.12, y: -radius * 0.05, width: radius * 0.24, height: radius * 0.6)
            context.addPath(CGPath(roundedRect: bar, cornerWidth: radius * 0.12, cornerHeight: radius * 0.12, transform: nil))
            context.fillPath()
            context.fillCircle(CGPoint(x: 0, y: -radius * 0.4), radius * 0.14, Tokens.Text.primary)
        }
    }
}
