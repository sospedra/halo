import HaloKit
import SwiftUI

/// Draws the lanes: a faint band per session, its segments, its marks, then the message arcs between lanes.
/// Working is solid, idle faint, needs you an amber outline, sleeping short ticks (§ Screens › History).
struct LanePainter {
    let scale: TimelineScale
    let lanes: [Lane]
    let arcs: [LaneArc]
    /// The height of one lane.
    let height: CGFloat

    func paint(_ context: inout GraphicsContext) {
        for (index, lane) in lanes.enumerated() {
            let row = LaneRow(top: CGFloat(index) * height, height: height, tone: lane.finish?.tones.light ?? Tokens.State.idle)
            band(row, &context)
            for segment in lane.segments { paint(segment, in: row, &context) }
            for mark in lane.marks { paint(mark, in: row, &context) }
        }
        let rows = Dictionary(uniqueKeysWithValues: lanes.enumerated().map { ($1.id, CGFloat($0) * height + height / 2) })
        for arc in arcs { paint(arc, rows: rows, &context) }
    }

    /// Where one lane sits and the tone of its session.
    struct LaneRow {
        let top: CGFloat
        let height: CGFloat
        let tone: Tone

        var middle: CGFloat { top + height / 2 }
    }

    private func band(_ row: LaneRow, _ context: inout GraphicsContext) {
        let inset = HistoryMetrics.bandInset
        let rect = CGRect(x: 0, y: row.top + inset, width: scale.width, height: max(0, row.height - 2 * inset))
        context.fill(Path(roundedRect: rect, cornerRadius: HistoryMetrics.segmentRadius), with: .color(Tokens.Text.primary.color.opacity(HistoryMetrics.laneStripe)))
    }

    private func paint(_ segment: LaneSegment, in row: LaneRow, _ context: inout GraphicsContext) {
        let start = scale.x(segment.start)
        let width = max(HistoryMetrics.segmentMinimum, scale.x(segment.end) - start)
        let rect = CGRect(x: start, y: row.middle - HistoryMetrics.segmentHeight / 2, width: width, height: HistoryMetrics.segmentHeight)
        let shape = Path(roundedRect: rect, cornerRadius: HistoryMetrics.segmentRadius)
        switch segment.look {
        case .working: context.fill(shape, with: .color(row.tone.color.opacity(HistoryMetrics.workingOpacity)))
        case .idle: context.fill(shape, with: .color(row.tone.color.opacity(HistoryMetrics.idleOpacity)))
        case .needsYou: waiting(shape, &context)
        case .sleeping: ticks(rect, tone: row.tone, &context)
        }
    }

    private func waiting(_ shape: Path, _ context: inout GraphicsContext) {
        context.fill(shape, with: .color(Tokens.State.needsYou.color.opacity(HistoryMetrics.needsYouFill)))
        context.stroke(shape, with: .color(Tokens.State.needsYou.color), lineWidth: HistoryMetrics.needsYouLine)
    }

    private func ticks(_ rect: CGRect, tone: Tone, _ context: inout GraphicsContext) {
        let size = HistoryMetrics.tick
        var x = rect.minX
        while x + size.width <= rect.maxX {
            let tick = CGRect(x: x, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            context.fill(Path(roundedRect: tick, cornerRadius: size.width / 2), with: .color(tone.color.opacity(HistoryMetrics.sleepingOpacity)))
            x += HistoryMetrics.tickSpacing
        }
    }

    private func paint(_ mark: LaneMark, in row: LaneRow, _ context: inout GraphicsContext) {
        let center = CGPoint(x: scale.x(mark.at), y: row.middle - HistoryMetrics.segmentHeight / 2 - HistoryMetrics.mark / 2)
        switch mark.kind {
        case .error: error(at: center, &context)
        case .file: paper(at: center, &context)
        }
    }

    private func error(at center: CGPoint, _ context: inout GraphicsContext) {
        let size = HistoryMetrics.mark
        let rect = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        context.fill(Path(ellipseIn: rect), with: .color(Tokens.State.error.color))
        let mark = Text("!").font(TextStyle.ui(TypeScale.caption, .bold).font).foregroundStyle(Tokens.Text.primary.color)
        context.draw(mark, at: center)
    }

    private func paper(at center: CGPoint, _ context: inout GraphicsContext) {
        let size = HistoryMetrics.paper
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        let fold = HistoryMetrics.paperFold
        context.fill(Path(roundedRect: rect, cornerRadius: HistoryMetrics.paperRadius), with: .color(Tokens.Node.paper.color))
        let corner = Path { path in
            path.move(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.minY + fold))
            path.closeSubpath()
        }
        context.fill(corner, with: .color(Tokens.Node.paperFold.color))
    }

    /// A message bows right from the sender's lane to the receiver's. A refused one is red and dashed.
    private func paint(_ arc: LaneArc, rows: [NodeID: CGFloat], _ context: inout GraphicsContext) {
        guard let from = rows[arc.from], let to = rows[arc.to] else { return }
        let x = scale.x(arc.at)
        let curve = Path { path in
            path.move(to: CGPoint(x: x, y: from))
            path.addQuadCurve(to: CGPoint(x: x, y: to), control: CGPoint(x: x + HistoryMetrics.arcBow, y: (from + to) / 2))
        }
        let tone = arc.refused ? Tokens.State.error : (lanes.first { $0.id == arc.from }?.finish?.tones.light ?? Tokens.Text.secondary)
        let style = StrokeStyle(lineWidth: HistoryMetrics.arcWidth, lineCap: .round, dash: arc.refused ? HistoryMetrics.arcDash : [])
        context.stroke(curve, with: .color(tone.color.opacity(arc.refused ? 1 : HistoryMetrics.arcOpacity)), style: style)
    }
}

/// Draws the strip over the lanes: the 5-hour window as it fills and resets, solid up to the playhead and
/// dashed after it, or tokens or cost per hour stacked by session.
struct UsagePainter {
    let scale: TimelineScale
    let tape: HistoryTape
    let mode: UsageMode
    let cache: Bool
    let playhead: Date

    func paint(_ context: inout GraphicsContext, size: CGSize) {
        switch mode {
        case .window: window(&context, size: size)
        case .tokens, .cost: stacks(&context, size: size)
        }
    }

    private func y(_ used: Double, _ size: CGSize) -> CGFloat {
        size.height - CGFloat(used) * (size.height - HistoryMetrics.tightGap)
    }

    private func window(_ context: inout GraphicsContext, size: CGSize) {
        let points = tape.usage.window.map { CGPoint(x: scale.x($0.at), y: y($0.used, size)) }
        guard let first = points.first, let last = points.last else { return }
        let line = Path { path in
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        var area = line
        area.addLine(to: CGPoint(x: last.x, y: size.height))
        area.addLine(to: CGPoint(x: first.x, y: size.height))
        area.closeSubpath()
        let split = scale.x(playhead)
        var past = context
        past.clip(to: Path(CGRect(x: 0, y: 0, width: split, height: size.height)))
        past.fill(area, with: .color(Tokens.Text.primary.color.opacity(HistoryMetrics.usageArea)))
        past.stroke(line, with: .color(Tokens.Text.primary.color.opacity(HistoryMetrics.usageLine)), lineWidth: HistoryMetrics.lineWidth)
        var after = context
        after.clip(to: Path(CGRect(x: split, y: 0, width: max(0, size.width - split), height: size.height)))
        let dashed = StrokeStyle(lineWidth: HistoryMetrics.lineWidth, dash: HistoryMetrics.arcDash)
        after.stroke(line, with: .color(Tokens.Text.primary.color.opacity(HistoryMetrics.usageLine)), style: dashed)
    }

    /// One column per hour. Each session adds its share in its finish, in lane order.
    private func stacks(_ context: inout GraphicsContext, size: CGSize) {
        let hours = tape.usage.hours
        let largest = hours.map(total).max() ?? 0
        guard largest > 0 else { return }
        for hour in hours {
            let gap = HistoryMetrics.columnGap
            let left = scale.x(hour.start) + gap
            let width = max(gap, scale.x(hour.start.addingTimeInterval(3_600)) - left - gap)
            var bottom = size.height
            for lane in tape.lanes {
                let height = CGFloat(amount(hour, lane.id) / largest) * (size.height - HistoryMetrics.tightGap)
                guard height > 0 else { continue }
                let rect = CGRect(x: left, y: bottom - height, width: width, height: height)
                context.fill(Path(rect), with: .color((lane.finish?.tones.light ?? Tokens.State.idle).color.opacity(HistoryMetrics.stackOpacity)))
                bottom -= height
            }
        }
    }

    private func total(_ hour: UsageTrack.Hour) -> Double {
        tape.lanes.reduce(0) { $0 + amount(hour, $1.id) }
    }

    private func amount(_ hour: UsageTrack.Hour, _ lane: NodeID) -> Double {
        switch mode {
        case .cost: NSDecimalNumber(decimal: hour.cost[lane] ?? 0).doubleValue
        default: Double(hour.tokens[lane]?.total(cache: cache) ?? 0)
        }
    }
}
