import HaloKit
import SwiftUI

/// The lower part of the timeline panel. From the top: the playhead's pill, the usage strip,
/// one lane per session, and the time axis. The names sit in a column on the left.
/// A drag scrubs the playhead. A click on a lane segment opens the inspector on that node at that moment.
struct LaneBoard: View {
    let history: HistoryController

    var body: some View {
        GeometryReader { proxy in
            let plot = max(1, proxy.size.width - HistoryMetrics.nameColumn - HistoryMetrics.plotTrailing)
            let scale = TimelineScale(axis: history.tape.axis, width: plot)
            let room = max(0, proxy.size.height - HistoryMetrics.pillHeight - HistoryMetrics.usageHeight - HistoryMetrics.axisHeight)
            let fit = LaneFit(count: history.tape.lanes.count, room: room)
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    UsageLabel(history: history)
                        .frame(width: HistoryMetrics.nameColumn, height: HistoryMetrics.usageHeight, alignment: .leading)
                    UsageStrip(history: history, scale: scale)
                        .frame(width: plot, height: HistoryMetrics.usageHeight)
                }
                .frame(height: HistoryMetrics.pillHeight + HistoryMetrics.usageHeight, alignment: .bottom)
                LaneRows(history: history, scale: scale, height: fit.height)
                    .scrolls(fit.overflows)
                    .frame(height: room, alignment: .top)
                HStack(spacing: 0) {
                    Color.clear.frame(width: HistoryMetrics.nameColumn)
                    AxisLabels(scale: scale, clock: history.clock)
                        .frame(width: plot)
                        .scrubs(history, scale)
                }
                .frame(height: HistoryMetrics.axisHeight)
            }
            .overlay(alignment: .topLeading) {
                Playhead(scale: scale, playhead: history.playhead, clock: history.clock)
                    .frame(width: plot, height: proxy.size.height)
                    .offset(x: HistoryMetrics.nameColumn)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The height of a lane: the board's 33 pt, less when many sessions share the room, down to a floor.
struct LaneFit: Equatable {
    let count: Int
    let room: CGFloat

    var height: CGFloat {
        guard count > 0 else { return HistoryMetrics.laneHeight }
        return min(HistoryMetrics.laneHeight, max(HistoryMetrics.minimumLane, (room / CGFloat(count)).rounded(.down)))
    }

    var overflows: Bool { CGFloat(count) * height > room }
}

extension View {
    /// Scrolls when the lanes do not fit, so a long range still shows every session.
    @ViewBuilder
    func scrolls(_ overflows: Bool) -> some View {
        if overflows { ScrollView(.vertical) { self } } else { self }
    }

    /// A drag moves the playhead along the axis.
    func scrubs(_ history: HistoryController, _ scale: TimelineScale) -> some View {
        contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: HistoryMetrics.dragDistance).onChanged { drag in history.scrub(to: scale.date(drag.location.x)) })
            .onTapGesture(coordinateSpace: .local) { point in history.scrub(to: scale.date(point.x)) }
    }
}

/// One row per session: its name in its finish on the left, its lane on the right.
struct LaneRows: View {
    let history: HistoryController
    let scale: TimelineScale
    let height: CGFloat

    var body: some View {
        let lanes = history.tape.lanes
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lanes) { lane in LaneName(lane: lane).frame(height: height) }
            }
            .frame(width: HistoryMetrics.nameColumn, alignment: .leading)
            SwiftUI.Canvas { context, _ in
                LanePainter(scale: scale, lanes: lanes, arcs: history.tape.arcs, height: height).paint(&context)
            }
            .frame(width: scale.width, height: height * CGFloat(lanes.count))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: HistoryMetrics.dragDistance).onChanged { drag in history.scrub(to: scale.date(drag.location.x)) })
            .onTapGesture(coordinateSpace: .local) { point in tap(at: point) }
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("Lanes")
            .accessibilityValue(history.caption.time)
            .accessibilityAdjustableAction { direction in
                history.adjust(by: direction == .increment ? 1 : -1)
            }
        }
    }

    /// A click on a segment inspects that session at that moment. A click elsewhere moves the playhead.
    private func tap(at point: CGPoint) {
        let moment = scale.date(point.x)
        let index = Int(point.y / height)
        let lanes = history.tape.lanes
        guard lanes.indices.contains(index), lanes[index].segments.contains(where: { $0.start <= moment && $0.end >= moment }) else {
            return history.scrub(to: moment)
        }
        history.inspect(lanes[index].id, at: moment)
    }
}

struct LaneName: View {
    let lane: Lane

    var body: some View {
        HStack(spacing: HistoryMetrics.gap) {
            Circle()
                .fill((lane.finish?.tones.light ?? Tokens.State.idle).color.opacity(HistoryMetrics.workingOpacity))
                .overlay(Circle().strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth))
                .frame(width: HistoryMetrics.finishDot, height: HistoryMetrics.finishDot)
            Text(lane.name)
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.primary.ink)
                .lineLimit(1)
        }
    }
}

/// The 5-hour window, or tokens or cost per hour. A click offers the three, and the cache tokens.
struct UsageLabel: View {
    let history: HistoryController
    @State private var choosing = false

    var body: some View {
        Button { choosing = true } label: {
            VStack(alignment: .leading, spacing: HistoryMetrics.lineGap) {
                Text(history.usageMode.title)
                    .haloFont(.ui(TypeScale.caption, .medium))
                    .foregroundStyle(Tokens.Text.secondary.ink)
                Text(detail)
                    .haloFont(.ui(TypeScale.caption, .regular))
                    .foregroundStyle(Tokens.Text.tertiary.ink)
            }
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose what the strip over the lanes shows")
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: HistoryMetrics.tightGap) {
                Choices(options: UsageMode.allCases, selected: history.usageMode, title: \.title) { history.usageMode = $0 }
                Toggle("Cache tokens", isOn: Bindable(history).cacheTokens)
                    .padding(.horizontal, HistoryMetrics.gap)
                    .padding(.bottom, HistoryMetrics.tightGap)
            }
        }
    }

    /// Resets 12:20 · 17:20 for the window. The tokens and cost strips say what they stack.
    private var detail: String {
        switch history.usageMode {
        case .window:
            let axis = history.tape.axis
            let resets = history.tape.usage.resets.filter { $0 >= axis.start && $0 <= axis.end.addingTimeInterval(UsageRecorder.length) }
            return resets.isEmpty ? "No reading" : "Resets " + resets.prefix(3).map(history.clock.time).joined(separator: " · ")
        case .tokens: return history.cacheTokens ? "By session, with cache" : "By session"
        case .cost: return "By session"
        }
    }
}

/// The strip over the lanes.
struct UsageStrip: View {
    let history: HistoryController
    let scale: TimelineScale

    var body: some View {
        SwiftUI.Canvas { context, size in
            UsagePainter(scale: scale, tape: history.tape, mode: history.usageMode, cache: history.cacheTokens, playhead: history.playhead)
                .paint(&context, size: size)
        }
        .scrubs(history, scale)
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(history.usageMode.title)
    }
}

/// The hour or day labels under the lanes.
struct AxisLabels: View {
    let scale: TimelineScale
    let clock: HistoryClock

    var body: some View {
        let ticks = scale.ticks(gap: HistoryMetrics.axisLabelGap, calendar: clock.calendar)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(ticks, id: \.self) { tick in
                Text(scale.label(tick, gap: HistoryMetrics.axisLabelGap, clock: clock))
                    .haloFont(.mono(TypeScale.caption, .regular))
                    .foregroundStyle(Tokens.Text.tertiary.ink)
                    .fixedSize()
                    .position(x: scale.x(tick), y: HistoryMetrics.axisHeight / 2)
            }
        }
    }
}

/// The playhead: a vertical line from under its pill to the axis, and the pill with its time.
/// VoiceOver reads the time as the value of the lanes, so the pill stays silent.
struct Playhead: View {
    let scale: TimelineScale
    let playhead: Date
    let clock: HistoryClock

    var body: some View {
        GeometryReader { proxy in
            let x = scale.x(playhead)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Tokens.Text.primary.color)
                    .frame(width: HistoryMetrics.playheadWidth, height: max(0, proxy.size.height - HistoryMetrics.pillHeight - HistoryMetrics.axisHeight))
                    .offset(x: x - HistoryMetrics.playheadWidth / 2, y: HistoryMetrics.pillHeight)
                Text(clock.time(playhead))
                    .haloFont(.mono(TypeScale.caption, .semibold))
                    .foregroundStyle(Tokens.Sky.base.color)
                    .padding(.horizontal, HistoryMetrics.pillPaddingX)
                    .frame(height: HistoryMetrics.pillHeight)
                    .background(Capsule().fill(Tokens.Text.primary.color))
                    .fixedSize()
                    .accessibilityHidden(true)
                    .position(x: x, y: HistoryMetrics.pillHeight / 2)
            }
        }
    }
}
