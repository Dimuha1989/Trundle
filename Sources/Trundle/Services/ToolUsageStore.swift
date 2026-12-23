import Foundation

/// Usage on this Mac split by tool. Only for people who have OpenCode:
/// without it there is a single tool and nothing to split.
@MainActor
final class ToolUsageStore: ObservableObject {
    /// Claude Code deletes its logs after about 30 days, so look no further.
    static let reach: TimeInterval = 5 * HistoryWeek.length

    @Published private(set) var buckets: [ToolBucket] = []
    private let openCode: OpenCodeReader?
    private let logs: LocalLogProvider?
    private var isReading = false

    var isAvailable: Bool { !buckets.isEmpty }

    init(openCode: OpenCodeReader = OpenCodeReader()) {
        self.openCode = openCode
        logs = openCode.exists ? LocalLogProvider(retention: Self.reach) : nil
    }

    /// Fixed data, for mock mode.
    init(mock: [ToolBucket]) {
        openCode = nil
        logs = nil
        buckets = mock
    }

    func refresh() async {
        guard let openCode, let logs, !isReading else { return }
        isReading = true
        defer { isReading = false }
        let since = Date().addingTimeInterval(-Self.reach)
        async let fromOpenCode = Task.detached(priority: .utility) { openCode.buckets(since: since) }.value
        let fromLogs = (try? await logs.claudeCodeBuckets()) ?? []
        guard let other = await fromOpenCode, !other.isEmpty else {
            buckets = []
            return
        }
        let new = fromLogs + other
        if new != buckets { buckets = new }
    }

    /// Invented data matching the mock weeks.
    static func mockBuckets(now: Date = Date()) -> [ToolBucket] {
        let first = HistoryRules.nearestHour(now.addingTimeInterval(-18 * 86_400))
        let deepSeek = Tool(name: "DeepSeek in OpenCode", limit: .separate)
        return (0..<(18 * 24)).flatMap { hour -> [ToolBucket] in
            let time = first.addingTimeInterval(Double(hour) * 3600)
            guard time < now, (9..<19).contains(Calendar.current.component(.hour, from: time)) else { return [] }
            let wave = (hour * 7) % 10
            return [ToolBucket(hour: time, tool: .claudeCode, replies: 6 + wave, newTokens: 40_000 + wave * 9_000),
                    ToolBucket(hour: time, tool: .claudeInOpenCode, replies: 2, newTokens: 9_000 + wave * 2_000),
                    ToolBucket(hour: time, tool: deepSeek, replies: 5, newTokens: 22_000 + (9 - wave) * 5_000)]
        }
    }
}
