import Foundation

/// Records weekly usage over time. Claude only reports the current figure,
/// so history exists only from when the app started recording.
///
/// Stored on this Mac as JSON lines in Application Support: times and
/// percentages only, nothing that identifies the account.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var weeks: [HistoryWeek] = []
    private var samples: [HistorySample] = []
    private let file: URL?

    static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Trundle/history.jsonl")
    }

    /// `file: nil` keeps history in memory only (mock mode).
    init(file: URL?, samples initial: [HistorySample] = []) {
        self.file = file
        samples = initial
        if let file, let data = try? Data(contentsOf: file) {
            let all = HistoryRules.decode(data)
            let cutoff = Date().addingTimeInterval(-HistoryRules.retention)
            samples = all.filter { $0.time >= cutoff }.sorted { $0.time < $1.time }
            if samples.count < all.count { try? HistoryRules.encode(samples).write(to: file, options: .atomic) }
        }
        weeks = HistoryRules.weeks(samples)
    }

    func record(_ snapshot: UsageSnapshot) {
        guard let sample = HistoryRules.sample(from: snapshot, after: samples.last) else { return }
        samples.append(sample)
        weeks = HistoryRules.weeks(samples)
        append(sample)
    }

    private func append(_ sample: HistorySample) {
        guard let file else { return }
        let line = HistoryRules.encode([sample])
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? line.write(to: file, options: .atomic)
        }
    }

    /// Invented data for mock mode: two past weeks and the current one.
    static func mockSamples(now: Date = Date()) -> [HistorySample] {
        let end = HistoryRules.windowEnd(now.addingTimeInterval(3 * 86_400 + 5 * 3600))
        return [(2, 88.0), (1, 61.0), (0, 38.0)].flatMap { weeksAgo, total -> [HistorySample] in
            let weekEnd = end.addingTimeInterval(-Double(weeksAgo) * HistoryWeek.length)
            let start = weekEnd.addingTimeInterval(-HistoryWeek.length)
            var used = 0.0
            return (0..<168).compactMap { hour in
                let time = start.addingTimeInterval(Double(hour) * 3600)
                let clock = Calendar.current.component(.hour, from: time)
                if (9..<19).contains(clock) { used += total / 70 * (0.5 + Double((hour * 7) % 10) / 10) }
                guard time < now, weeksAgo != 1 || !(60..<84).contains(hour) else { return nil }   // a gap, as if asleep
                return HistorySample(time: time, weekly: used.rounded(), resetsAt: weekEnd)
            }
        }
    }
}
