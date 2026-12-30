import Foundation

/// Usage on this Mac split by tool, with an estimate of each one's share of
/// the weekly limit.
@MainActor
final class ToolUsageStore: ObservableObject {
    /// Claude Code deletes its logs after about 30 days, so look no further.
    static let reach: TimeInterval = 5 * HistoryWeek.length

    struct Contents: Equatable {
        var buckets: [ToolBucket] = []
        var work: [ClaudeWork] = []
        /// Nil until there are enough readings to learn it.
        var costPerPoint: Double?
        var hasOpenCode = false
    }

    @Published private(set) var contents = Contents()
    private let openCode: OpenCodeReader?
    private let logs: LocalLogProvider?
    private var isReading = false

    /// With one tool and no estimate there would be nothing to split.
    var isAvailable: Bool { contents.hasOpenCode || contents.costPerPoint != nil }

    init(openCode: OpenCodeReader = OpenCodeReader()) {
        self.openCode = openCode
        logs = LocalLogProvider(retention: Self.reach)
    }

    /// Fixed data, for mock mode.
    init(mock: Contents) {
        openCode = nil
        logs = nil
        contents = mock
    }

    /// New tokens Claude used on this Mac since a time, however it was started.
    func newTokens(since start: Date?) -> Int? {
        guard let start, logs != nil || !contents.work.isEmpty else { return nil }
        return contents.work.filter { $0.time >= start }.map(\.newTokens).reduce(0, +)
    }

    func refresh(weeks: [HistoryWeek]) async {
        guard let openCode, let logs, !isReading else { return }
        isReading = true
        defer { isReading = false }
        let since = Date().addingTimeInterval(-Self.reach)
        let found = await Task.detached(priority: .utility) { () -> Contents in
            let other = openCode.buckets(since: since) ?? []
            let own = (try? await logs.claudeWork()) ?? (buckets: [], work: [])
            return Contents(buckets: own.buckets + other, work: own.work,
                            costPerPoint: LimitSplit.costPerPoint(weeks.filter { $0.end > since }, work: own.work),
                            hasOpenCode: !other.isEmpty)
        }.value
        if found != contents { contents = found }
    }

    /// Invented data matching the mock weeks.
    static func mockContents(now: Date = Date()) -> Contents {
        let first = HistoryRules.nearestHour(now.addingTimeInterval(-18 * 86_400))
        let deepSeek = Tool(name: "DeepSeek in OpenCode", limit: .separate)
        var contents = Contents(costPerPoint: 1, hasOpenCode: true)
        for hour in 0..<(18 * 24) {
            let time = first.addingTimeInterval(Double(hour) * 3600)
            guard time < now, (9..<19).contains(Calendar.current.component(.hour, from: time)) else { continue }
            let wave = (hour * 7) % 10
            contents.buckets += [ToolBucket(hour: time, tool: .claudeCode, replies: 6 + wave, newTokens: 40_000 + wave * 9_000),
                                 ToolBucket(hour: time, tool: .claudeInOpenCode, replies: 2, newTokens: 9_000 + wave * 2_000),
                                 ToolBucket(hour: time, tool: deepSeek, replies: 5, newTokens: 22_000 + (9 - wave) * 5_000)]
            contents.work += [ClaudeWork(time: time, cost: 0.24, newTokens: 40_000 + wave * 9_000, tool: .claudeCode),
                              ClaudeWork(time: time, cost: 0.06, newTokens: 9_000 + wave * 2_000, tool: .claudeInOpenCode)]
        }
        return contents
    }
}
