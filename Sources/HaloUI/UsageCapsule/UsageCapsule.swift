import HaloKit
import SwiftUI

/// The usage capsule at the bottom left of the window. It reads the World and redraws each minute,
/// so the pace and the age of a reading stay current.
public struct UsageCapsuleView: View {
    /// A World as it is, or the window's model, whose summary changes only when a figure did.
    private enum Source {
        case world(World)
        case model(ShellModel)
    }

    private let source: Source
    private let options: UsageSummary.Options

    public init(world: World, options: UsageSummary.Options = UsageSummary.Options()) {
        source = .world(world)
        self.options = options
    }

    public init(model: ShellModel, options: UsageSummary.Options = UsageSummary.Options()) {
        source = .model(model)
        self.options = options
    }

    public var body: some View {
        TimelineView(.everyMinute) { context in
            UsageCapsule(summary: summary(at: context.date))
        }
    }

    private func summary(at now: Date) -> UsageSummary {
        switch source {
        case .world(let world): .make(world, now: now, options: options)
        case .model(let model): model.usage(at: now, options: options)
        }
    }
}

/// The capsule for one summary. A part with no reading is left out. An empty summary draws nothing.
public struct UsageCapsule: View {
    public let summary: UsageSummary

    public init(summary: UsageSummary) {
        self.summary = summary
    }

    public var body: some View {
        if !summary.isEmpty {
            HStack(spacing: UsageCapsuleMetrics.spacing) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { CapsuleDivider() }
                    part
                }
            }
            .padding(.horizontal, UsageCapsuleMetrics.padding.horizontal)
            .padding(.vertical, UsageCapsuleMetrics.padding.vertical)
            .haloGlass(Capsule())
            .accessibilityElement(children: .combine)
        }
    }

    private var parts: [AnyView] {
        var parts: [AnyView] = []
        if let gauge = summary.gauge { parts.append(AnyView(GaugePart(gauge: gauge))) }
        if let week = summary.week { parts.append(AnyView(WeekPart(bar: week))) }
        if summary.totals != nil || summary.counts != nil {
            parts.append(AnyView(CapsuleLines(first: summary.totals, second: summary.counts)))
        }
        return parts
    }
}

/// Two lines: a primary one and a secondary one under it.
private struct CapsuleLines: View {
    let first: String?
    let second: String?

    var body: some View {
        VStack(alignment: .leading, spacing: UsageCapsuleMetrics.lineSpacing) {
            if let first { Text(first).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink) }
            if let second { Text(second).haloFont(.ui(TypeScale.caption, .regular)).foregroundStyle(Tokens.Text.secondary.ink) }
        }
        .lineLimit(1)
    }
}

/// The 5-hour window: the ring gauge with its percent and pace tick, then its two lines.
private struct GaugePart: View {
    let gauge: UsageSummary.Gauge

    var body: some View {
        HStack(spacing: UsageCapsuleMetrics.spacing) {
            CapsuleRing(gauge: gauge)
            CapsuleLines(first: gauge.title, second: gauge.detail)
        }
    }
}

private struct CapsuleRing: View {
    let gauge: UsageSummary.Gauge

    var tone: Color {
        switch gauge.tone {
        case .normal: Tokens.Text.primary.color
        case .warning: Tokens.State.needsYou.color
        case .limited: Tokens.State.error.color
        }
    }

    var body: some View {
        ZStack {
            Circle().stroke(Tokens.Node.track.color, lineWidth: UsageCapsuleMetrics.gaugeLine)
            Circle()
                .trim(from: 0, to: gauge.used)
                .stroke(tone, style: StrokeStyle(lineWidth: UsageCapsuleMetrics.gaugeLine, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let pace = gauge.pace { PaceTick(share: pace) }
            Text("\(Int((gauge.used * 100).rounded()))")
                .haloFont(.mono(TypeScale.caption, .semibold))
                .foregroundStyle(tone)
        }
        .frame(width: UsageCapsuleMetrics.gauge, height: UsageCapsuleMetrics.gauge)
    }
}

/// A short radial mark on the ring at the elapsed share of the window.
private struct PaceTick: View {
    let share: Double

    var body: some View {
        GeometryReader { space in
            let radius = space.size.width / 2
            let reach = UsageCapsuleMetrics.gaugeLine / 2 + UsageCapsuleMetrics.paceTick
            Path { path in
                path.move(to: CGPoint(x: radius, y: reach * 2))
                path.addLine(to: CGPoint(x: radius, y: 0))
            }
            .offset(y: -reach + UsageCapsuleMetrics.gaugeLine / 2)
            .stroke(Tokens.Text.secondary.color, lineWidth: Metrics.hairlineWidth * 2)
            .rotationEffect(.radians(share * 2 * .pi))
        }
    }
}

/// The week window: its title and percent over a thin bar. A long value, such as the age of a stale reading,
/// widens the part and stays on one line.
private struct WeekPart: View {
    let bar: UsageSummary.Bar

    var body: some View {
        VStack(alignment: .leading, spacing: UsageCapsuleMetrics.lineSpacing * 2) {
            HStack {
                Text(bar.title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                Spacer(minLength: UsageCapsuleMetrics.spacing)
                Text(bar.value).haloFont(.mono(TypeScale.caption, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
            }
            .lineLimit(1)
            .fixedSize()
            Capsule()
                .fill(Tokens.Node.track.color)
                .overlay(alignment: .leading) {
                    Capsule().fill(Tokens.Text.primary.color)
                        .frame(width: UsageCapsuleMetrics.weekBar.width * bar.used)
                }
                .frame(width: UsageCapsuleMetrics.weekBar.width, height: UsageCapsuleMetrics.weekBar.height)
        }
        .frame(minWidth: UsageCapsuleMetrics.weekBar.width, alignment: .leading)
    }
}

/// The hairline between two parts.
private struct CapsuleDivider: View {
    var body: some View {
        Rectangle()
            .fill(Tokens.hairline.color)
            .frame(width: UsageCapsuleMetrics.divider.width, height: UsageCapsuleMetrics.divider.height)
    }
}
