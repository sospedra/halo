import HaloKit
import AppKit

/// What the bitmap of a session body depends on. Two nodes with the same key share one texture.
struct SessionBodyKey: Hashable {
    var shape: NodeDrawing.Shape
    /// R in half points.
    var halfPoints: Int
    var light: Tone
    var deep: Tone
    /// The ring fill in whole percent. The ring redraws only when context moves by 1% or more.
    var percent: Int
    /// Activity bars in eighths.
    var bars: [UInt8]
    var opacity: Double
    var teammate: Bool
    /// Dots left on the ring of a sleeping session.
    var dotsLeft: Int
    var scale: CGFloat

    init(_ drawing: NodeDrawing, scale: CGFloat) {
        let tones = drawing.tones ?? NodeRaster.fallback
        shape = drawing.shape
        halfPoints = Int((drawing.radius * 2).rounded())
        light = tones.light
        deep = tones.deep
        percent = Int(((drawing.context ?? 0) * 100).rounded())
        bars = drawing.bars.map { UInt8((min(max($0, 0), 1) * 8).rounded()) }
        opacity = drawing.bodyOpacity
        teammate = drawing.teammate
        dotsLeft = SessionRaster.dotsLeft(drawing)
        self.scale = scale
    }

    var geometry: SessionGeometry { SessionGeometry(ringRadius: Double(halfPoints) / 2) }
}

/// Draws the ring, the gap, the disc, the bars and the other session states into one bitmap.
enum SessionRaster {
    static func body(_ key: SessionBodyKey) -> CGImage? {
        let geometry = key.geometry
        let canvas = Canvas.square(radius: geometry.teammateRadius, margin: 2, scale: key.scale)
        return canvas.image { context in
            context.setAlpha(key.opacity)
            switch key.shape {
            case .dormant: dormant(context, key)
            case .sleeping: sleeping(context, key)
            default: awake(context, key)
            }
            if key.teammate { context.strokeCircle(geometry.teammateRadius, Metrics.hairlineWidth, key.light.opacity(ShapeMetrics.dormantOpacity)) }
        }
    }

    static func awake(_ context: CGContext, _ key: SessionBodyKey) {
        let geometry = key.geometry
        track(context, geometry)
        RingFill(geometry: geometry, share: Double(key.percent) / 100, tone: key.light).draw(context)
        disc(context, key, opacity: 1)
        bars(context, key)
    }

    static func sleeping(_ context: CGContext, _ key: SessionBodyKey) {
        let geometry = key.geometry
        disc(context, key, opacity: ShapeMetrics.sleepingDiscOpacity)
        clock(context, geometry.discRadius)
        dotRow(context, key)
    }

    static func dormant(_ context: CGContext, _ key: SessionBodyKey) {
        context.setLineDash(phase: 0, lengths: ShapeMetrics.dormantDash.map { CGFloat($0) })
        context.strokeCircle(key.geometry.ringRadius, ShapeMetrics.dormantWidth, key.light.opacity(ShapeMetrics.dormantOpacity))
        context.setLineDash(phase: 0, lengths: [])
    }

    /// The track runs all around the ring except the gap.
    static func track(_ context: CGContext, _ geometry: SessionGeometry) {
        let gap = SessionGeometry.gapCenter
        let path = context.arcPath(radius: geometry.ringRadius, from: gap - geometry.gapHalfAngle, to: gap + geometry.gapHalfAngle - 2 * .pi)
        context.addPath(path)
        context.setStrokeColor(Tokens.Node.track.cgColor)
        context.setLineWidth(geometry.ringWidth)
        context.setLineCap(.butt)
        context.strokePath()
    }

    /// The disc: a gradient from top to bottom, leaning right, with an inner edge.
    static func disc(_ context: CGContext, _ key: SessionBodyKey, opacity: Double) {
        let radius = key.geometry.discRadius
        context.saveGState()
        context.setAlpha(key.opacity * opacity)
        NodeRaster.disc(context, radius: radius, tones: FinishTones.pair(key.light, key.deep))
        context.restoreGState()
    }

    /// Seven bars, newest on the right, scaled to the busiest bucket. A quiet bucket draws a dot.
    static func bars(_ context: CGContext, _ key: SessionBodyKey) {
        let geometry = key.geometry
        let width = geometry.barWidth
        let step = width + geometry.barGap
        let values = key.bars.count == SessionGeometry.barCount ? key.bars : Array(repeating: 0, count: SessionGeometry.barCount)
        let left = -step * Double(SessionGeometry.barCount - 1) / 2
        context.setFillColor(Tokens.Node.mark.cgColor)
        for (index, value) in values.enumerated() {
            let height = max(width, geometry.barHeight * Double(value) / 8)
            let rect = CGRect(x: left + step * Double(index) - width / 2, y: -height / 2, width: width, height: height)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
        }
        context.fillPath()
    }

    /// A clock face in place of the bars.
    static func clock(_ context: CGContext, _ radius: Double) {
        context.setStrokeColor(Tokens.Node.mark.cgColor)
        context.setLineCap(.round)
        let hands = ShapeDetail.clock
        context.setLineWidth(max(hands.minimumWidth, radius * hands.width))
        context.move(to: .zero)
        context.addLine(to: polar(radius * hands.minute, .pi / 2))
        context.move(to: .zero)
        context.addLine(to: polar(radius * hands.hour, -.pi / 6))
        context.strokePath()
    }

    /// The ring of a sleeping session: a row of dots that empties as the wake time nears, with a head dot.
    static func dotRow(_ context: CGContext, _ key: SessionBodyKey) {
        let geometry = key.geometry
        let angles = dotAngles(geometry)
        for (index, angle) in angles.enumerated() {
            let left = index < key.dotsLeft
            let head = index == key.dotsLeft - 1
            let dots = ShapeDetail.sleepingDots
            let radius = geometry.ringWidth * (head ? dots.head : dots.other)
            context.fillCircle(polar(geometry.ringRadius, angle), radius, left ? key.light.opacity(dots.opacity) : Tokens.Node.track)
        }
    }

    static func dotAngles(_ geometry: SessionGeometry) -> [Double] {
        let span = 2 * .pi - 2 * geometry.gapHalfAngle
        let count = max(1, Int(span * geometry.ringRadius / ShapeMetrics.sleepingDotSpacing))
        let start = SessionGeometry.gapCenter - geometry.gapHalfAngle
        return (0..<count).map { start - span * (Double($0) + 0.5) / Double(count) }
    }

    static func dotsLeft(_ drawing: NodeDrawing) -> Int {
        guard drawing.shape == .sleeping, let wait = drawing.wait else { return 0 }
        let count = dotAngles(SessionGeometry(ringRadius: drawing.radius)).count
        return Int((Double(count) * wait).rounded(.up))
    }
}

/// The ring fill: it starts after the gap and runs clockwise over the share of the ring.
/// Opacity rises from 12% at the start to 85% at the tip. Round cap at the tip only.
struct RingFill {
    let geometry: SessionGeometry
    let share: Double
    let tone: Tone

    func draw(_ context: CGContext) {
        guard share > 0 else { return }
        let start = SessionGeometry.gapCenter - geometry.gapHalfAngle
        let sweep = share * (2 * .pi - 2 * geometry.gapHalfAngle)
        let tip = start - sweep
        context.saveGState()
        context.addPath(context.arcPath(radius: geometry.ringRadius, from: start, to: tip))
        context.setLineWidth(geometry.ringWidth)
        context.setLineCap(.butt)
        context.replacePathWithStrokedPath()
        let cap = polar(geometry.ringRadius, tip)
        let half = geometry.ringWidth / 2
        context.addEllipse(in: CGRect(x: cap.x - half, y: cap.y - half, width: 2 * half, height: 2 * half))
        context.clip()
        if let ramp = ramp(sweep: sweep) {
            CGContextDrawConicGradient(context, ramp, .zero, tip)
        }
        context.restoreGState()
    }

    /// A conic gradient that starts at the tip and turns counterclockwise back to the start of the fill.
    func ramp(sweep: Double) -> CGGradient? {
        let steps = 24
        let end = sweep / (2 * .pi)
        var tones: [Tone] = []
        var locations: [CGFloat] = []
        for step in 0...steps {
            let location = end * Double(step) / Double(steps)
            tones.append(tone.opacity(SessionGeometry.fillOpacity(1 - Double(step) / Double(steps))))
            locations.append(location)
        }
        tones.append(tone.opacity(SessionGeometry.fillOpacity(1)))
        locations.append(1)
        return gradient(tones, locations)
    }
}

/// Shared drawing of discs and fallbacks.
enum NodeRaster {
    static let fallback = Finish.sierra.tones

    /// A disc: mix(light, deep, 0.4), mix(light, deep, 0.78), mix(deep, black, 0.2), top to bottom, leaning right.
    static func disc(_ context: CGContext, radius: Double, tones: FinishTones) {
        let mixes = ShapeMetrics.discMixes
        let stops = [
            tones.light.mix(tones.deep, mixes.top),
            tones.light.mix(tones.deep, mixes.middle),
            tones.deep.mix(Tokens.Node.black, mixes.bottom),
        ]
        context.saveGState()
        context.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
        context.clip()
        if let fill = gradient(stops, [0, 0.55, 1]) {
            context.drawLinearGradient(
                fill, start: CGPoint(x: -radius * 0.35, y: radius), end: CGPoint(x: radius * 0.35, y: -radius),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        context.restoreGState()
        let edge = ShapeMetrics.innerEdgeWidth
        context.strokeCircle(radius - edge / 2, edge, Tokens.Node.innerEdge)
    }
}

extension FinishTones {
    /// A pair of tones with no sky field, for drawing.
    static func pair(_ light: Tone, _ deep: Tone) -> FinishTones {
        FinishTones(light: light, deep: deep, skyField: deep)
    }
}
