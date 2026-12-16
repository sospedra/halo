import Foundation

/// The x of a moment on the lanes, and the moment at an x. The axis spans the plot's width.
public struct TimelineScale: Sendable, Equatable {
    /// Tick steps in seconds, from 5 minutes to a week.
    static let steps: [TimeInterval] = [300, 600, 900, 1_800, 3_600, 7_200, 10_800, 21_600, 43_200, 86_400, 172_800, 432_000, 604_800]

    public let axis: DateInterval
    public let width: CGFloat

    public init(axis: DateInterval, width: CGFloat) {
        self.axis = axis
        self.width = width
    }

    public func x(_ date: Date) -> CGFloat {
        guard axis.duration > 0 else { return 0 }
        return CGFloat(date.timeIntervalSince(axis.start) / axis.duration) * width
    }

    public func date(_ x: CGFloat) -> Date {
        guard width > 0 else { return axis.start }
        let share = Double(min(max(x / width, 0), 1))
        return axis.start.addingTimeInterval(share * axis.duration)
    }

    /// The smallest step whose labels keep `gap` points apart.
    public func step(gap: CGFloat) -> TimeInterval {
        let fits = Self.steps.first { width * CGFloat($0 / max(axis.duration, 1)) >= gap }
        return fits ?? Self.steps[Self.steps.count - 1]
    }

    /// The ticks at whole steps of local time, from the start of the axis to its end.
    public func ticks(gap: CGFloat, calendar: Calendar) -> [Date] {
        let step = step(gap: gap)
        let offset = TimeInterval(calendar.timeZone.secondsFromGMT(for: axis.start))
        let local = axis.start.timeIntervalSinceReferenceDate + offset
        var tick = Date(timeIntervalSinceReferenceDate: (local / step).rounded(.up) * step - offset)
        var ticks: [Date] = []
        while tick <= axis.end {
            ticks.append(tick)
            tick = tick.addingTimeInterval(step)
        }
        return ticks
    }

    /// An hour or a day label, by the step.
    public func label(_ tick: Date, gap: CGFloat, clock: HistoryClock) -> String {
        step(gap: gap) < 86_400 ? clock.time(tick) : clock.shortDay(tick)
    }
}
