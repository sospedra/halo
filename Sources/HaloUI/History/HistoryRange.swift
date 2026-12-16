import Foundation

/// The span the timeline covers. A click on the range title offers these five.
public enum HistoryRange: String, Sendable, CaseIterable, Identifiable {
    case hour, today, day, week, month

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hour: "1 hour"
        case .today: "Today"
        case .day: "24 hours"
        case .week: "7 days"
        case .month: "30 days"
        }
    }

    /// The moments the range covers, up to now.
    public func interval(now: Date, calendar: Calendar) -> DateInterval {
        let start: Date =
            switch self {
            case .hour: now.addingTimeInterval(-3_600)
            case .today: calendar.startOfDay(for: now)
            case .day: now.addingTimeInterval(-86_400)
            case .week: calendar.startOfDay(for: calendar.date(byAdding: .day, value: -6, to: now) ?? now)
            case .month: calendar.startOfDay(for: calendar.date(byAdding: .day, value: -29, to: now) ?? now)
            }
        return DateInterval(start: min(start, now), end: now)
    }

    /// The span the axis draws: whole hours or whole days around the interval.
    /// Today starts at the hour of its first event, so a day that began at nine draws from nine.
    public func axis(_ interval: DateInterval, firstEvent: Date?, calendar: Calendar) -> DateInterval {
        let clock = HistoryClock(calendar: calendar)
        switch self {
        case .hour:
            return interval
        case .today:
            let start = max(interval.start, clock.hourStart(firstEvent ?? interval.start))
            return DateInterval(start: start, end: max(clock.hourEnd(interval.end), start.addingTimeInterval(3_600)))
        case .day:
            return DateInterval(start: clock.hourStart(interval.start), end: clock.hourEnd(interval.end))
        case .week, .month:
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: interval.end)) ?? interval.end
            return DateInterval(start: calendar.startOfDay(for: interval.start), end: end)
        }
    }

    /// The header title, such as Today, 09:00 – 15:00.
    public func caption(_ axis: DateInterval, calendar: Calendar) -> String {
        let clock = HistoryClock(calendar: calendar)
        let last = axis.end.addingTimeInterval(-1)
        switch self {
        case .hour, .today: return "\(title), \(clock.time(axis.start)) – \(clock.time(axis.end))"
        case .day: return "\(title), \(clock.weekday(axis.start)) \(clock.time(axis.start)) – \(clock.weekday(axis.end)) \(clock.time(axis.end))"
        case .week, .month: return "\(title), \(clock.shortDay(axis.start)) – \(clock.shortDay(last))"
        }
    }
}

/// Times and days as the History screen writes them: 14:32, Tuesday 15 Dec, 15 Dec, Tue.
public struct HistoryClock: Sendable {
    public let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    public func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.weekday, .day, .month], from: date)
        return "\(name(calendar.weekdaySymbols, parts.weekday)) \(parts.day ?? 0) \(name(calendar.shortMonthSymbols, parts.month))"
    }

    public func shortDay(_ date: Date) -> String {
        let parts = calendar.dateComponents([.day, .month], from: date)
        return "\(parts.day ?? 0) \(name(calendar.shortMonthSymbols, parts.month))"
    }

    public func weekday(_ date: Date) -> String {
        name(calendar.shortWeekdaySymbols, calendar.component(.weekday, from: date))
    }

    func hourStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .hour, for: date)?.start ?? date
    }

    /// The next whole hour, or the moment itself when it is one.
    func hourEnd(_ date: Date) -> Date {
        let start = hourStart(date)
        return start == date ? date : start.addingTimeInterval(3_600)
    }

    private func name(_ symbols: [String], _ index: Int?) -> String {
        guard let index, symbols.indices.contains(index - 1) else { return "" }
        return symbols[index - 1]
    }
}
