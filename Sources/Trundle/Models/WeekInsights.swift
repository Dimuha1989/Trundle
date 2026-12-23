import Foundation

/// Where the week is heading if usage carries on at its average rate so far.
enum Pace: Equatable {
    case reached
    case reaches(Date)
    case finishes(Double)

    /// Too little of the week has passed for an average to mean anything.
    static let warmUp: TimeInterval = 12 * 3600

    static func forecast(used: Double?, resetsAt: Date?, now: Date) -> Pace? {
        guard let used, let resetsAt else { return nil }
        if used >= 100 { return .reached }
        let elapsed = HistoryWeek.length - resetsAt.timeIntervalSince(now)
        guard elapsed >= warmUp, elapsed <= HistoryWeek.length, used > 0 else { return nil }
        let projected = used / elapsed * HistoryWeek.length
        guard projected >= 100 else { return .finishes(projected) }
        return .reaches(now.addingTimeInterval((100 - used) / used * elapsed))
    }

    func text(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .reached:
            return "Weekly limit reached"
        case .finishes(let percent):
            return "On track to finish the week at about \(Formatting.percent(percent))"
        case .reaches(let date):
            var time = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            var day = time
            time = time.hour().minute()
            day = day.weekday(.wide)
            let hour = HistoryRules.nearestHour(date)
            let when = calendar.isDate(hour, inSameDayAs: now) ? "today" : "on \(hour.formatted(day))"
            return "At this pace you'll reach 100% around \(hour.formatted(time)) \(when)"
        }
    }
}

extension HistoryRules {
    static func nearestHour(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded() * 3600)
    }

    /// The running total at a moment, or nil if no reading is near enough.
    static func total(of week: HistoryWeek, at date: Date) -> Double? {
        guard let before = week.samples.last(where: { $0.time <= date }) else { return nil }
        if let after = week.samples.first(where: { $0.time > date }) {
            let gap = after.time.timeIntervalSince(before.time)
            guard gap <= longestSpread else { return nil }
            return before.weekly + (after.weekly - before.weekly) * date.timeIntervalSince(before.time) / gap
        }
        return date.timeIntervalSince(before.time) <= 12 * 3600 ? before.weekly : nil
    }

    /// Compares a week with the one before it: at the same point for the
    /// week in progress, or at the end for a finished one. Nil when either
    /// side wasn't recorded.
    static func comparison(_ week: HistoryWeek, in weeks: [HistoryWeek], now: Date) -> String? {
        guard let previous = weeks.first(where: { abs($0.end.timeIntervalSince(week.start)) < 3600 }) else { return nil }
        let running = now < week.end
        let point = running ? now : week.end
        guard let this = total(of: week, at: point),
              let that = total(of: previous, at: point.addingTimeInterval(-HistoryWeek.length)) else { return nil }
        let difference = Int((this - that).rounded())
        let reference = running ? "this time last week" : "the week before"
        switch difference {
        case 0: return "Same as \(reference)"
        case 1, -1: return "1 point \(difference > 0 ? "more" : "less") than \(reference)"
        default: return "\(abs(difference)) points \(difference > 0 ? "more" : "less") than \(reference)"
        }
    }

    /// The day with the most recorded usage, once there are days to compare.
    static func busiest(_ days: [DayUsage]) -> DayUsage? {
        let used = days.filter { $0.used >= 0.5 && $0.quality != .unknown }
        return used.count > 1 ? used.max { $0.used < $1.used } : nil
    }
}
