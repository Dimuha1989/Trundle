import Foundation

/// One recorded reading of the weekly limit.
struct HistorySample: Codable, Equatable, Sendable {
    let time: Date
    let weekly: Double      // 0 to 100
    let resetsAt: Date      // end of the weekly window it belongs to
}

/// All readings from one weekly window, from reset to reset.
struct HistoryWeek: Equatable, Identifiable {
    static let length: TimeInterval = 7 * 86_400
    let end: Date
    let samples: [HistorySample]

    var id: Date { end }
    var start: Date { end.addingTimeInterval(-Self.length) }

    /// The reading closest in time to `date` (for the hover readout).
    func nearest(to date: Date) -> HistorySample? {
        samples.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
    }
}

/// Pure history rules, kept apart from the file handling so they can be tested.
enum HistoryRules {
    /// Unchanged readings are kept this often, to show the app was running.
    static let heartbeat: TimeInterval = 3600
    static let retention: TimeInterval = 26 * HistoryWeek.length

    /// Reset times can differ slightly between reports, so round to 10
    /// minutes; otherwise one week would split into several.
    static func windowEnd(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 600).rounded() * 600)
    }

    /// The sample to store for a snapshot, or nil if there is nothing new.
    /// Local estimates are never stored: they measure something else.
    static func sample(from s: UsageSnapshot, after last: HistorySample?) -> HistorySample? {
        guard !s.isLocalEstimate, let weekly = s.weeklyUsedPercent, let resets = s.weeklyResetsAt else { return nil }
        let new = HistorySample(time: s.fetchedAt, weekly: weekly, resetsAt: windowEnd(resets))
        if let last, last.weekly == new.weekly, last.resetsAt == new.resetsAt,
           new.time.timeIntervalSince(last.time) < heartbeat { return nil }
        return new
    }

    /// Groups samples into weeks, newest week first.
    static func weeks(_ samples: [HistorySample]) -> [HistoryWeek] {
        Dictionary(grouping: samples, by: \.resetsAt)
            .map { HistoryWeek(end: $0.key, samples: $0.value.sorted { $0.time < $1.time }) }
            .sorted { $0.end > $1.end }
    }

    /// One JSON object per line; unreadable lines are skipped.
    static func decode(_ data: Data) -> [HistorySample] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(HistorySample.self, from: $0) }
    }

    static func encode(_ samples: [HistorySample]) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return samples.reduce(into: Data()) { data, sample in
            guard let line = try? encoder.encode(sample) else { return }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
    }
}

/// Share of the weekly limit used on one calendar day of a weekly window.
/// The first and last days are usually partial: the week resets mid-day.
struct DayUsage: Equatable, Identifiable {
    enum Quality: Equatable {
        case exact
        /// Readings are missing around midnight, so the split between two
        /// days is spread evenly over the gap.
        case estimated
        /// Part of the day falls in a long gap; the true figure is higher or equal.
        case atLeast
        /// No readings cover the day.
        case unknown
    }
    let start: Date
    let end: Date
    var used: Double
    var quality: Quality

    var id: Date { start }
}

extension HistoryRules {
    /// Readings this close together are treated as continuous.
    static let continuous: TimeInterval = 3 * 3600
    /// Usage across a longer gap than this isn't assigned to any day.
    static let longestSpread: TimeInterval = 24 * 3600

    /// Usage per calendar day, up to the last reading. The limit starts at 0
    /// at the reset, so that counts as a reading. Drops (a limit reset by
    /// Anthropic mid-week) count as no usage.
    static func days(_ week: HistoryWeek, calendar: Calendar = .current) -> [DayUsage] {
        guard let last = week.samples.last else { return [] }
        var days: [DayUsage] = []
        var day = calendar.startOfDay(for: week.start)
        while day < week.end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            let start = max(day, week.start)
            if start <= last.time {
                days.append(DayUsage(start: start, end: min(next, week.end), used: 0, quality: .unknown))
            }
            day = next
        }

        var covered = Set<Int>(), missing = Set<Int>(), spread = Set<Int>()
        var from = (time: week.start, value: 0.0)
        for sample in week.samples {
            let to = (time: min(max(sample.time, from.time), week.end), value: sample.weekly)
            let length = to.time.timeIntervalSince(from.time), used = max(0, to.value - from.value)
            let touched = days.indices.filter { days[$0].start < to.time && days[$0].end > from.time }
            for i in touched {
                if length > longestSpread { missing.insert(i); continue }
                let overlap = min(days[i].end, to.time).timeIntervalSince(max(days[i].start, from.time))
                days[i].used += used * overlap / length
                covered.insert(i)
                if length > continuous, used > 0, touched.count > 1 { spread.insert(i) }
            }
            // A lone reading at the very start of a day still covers it.
            if let i = days.lastIndex(where: { $0.start <= to.time }) { covered.insert(i) }
            from = to
        }
        for i in days.indices {
            days[i].quality = !covered.contains(i) ? .unknown
                : missing.contains(i) ? .atLeast
                : spread.contains(i) ? .estimated : .exact
        }
        return days
    }
}
