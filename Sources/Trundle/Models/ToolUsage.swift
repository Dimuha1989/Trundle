import Foundation

/// Something on this Mac that uses AI models, as shown in the By tool view.
struct Tool: Hashable, Sendable {
    enum ClaudeLimit: Hashable, Sendable {
        case uses, separate, unknown
    }
    let name: String
    let limit: ClaudeLimit

    static let claudeCode = Tool(name: "Claude Code", limit: .uses)
    static let claudeInOpenCode = Tool(name: "Claude in OpenCode", limit: .uses)
    static let other = Tool(name: "Other models", limit: .unknown)
}

/// Usage in one hour. "New" tokens leave out text the model had already
/// cached and only re-read, which would otherwise drown out everything else.
struct ToolBucket: Equatable, Sendable {
    let hour: Date
    let tool: Tool
    var replies: Int
    var newTokens: Int
}

struct ToolTotal: Equatable, Identifiable {
    let tool: Tool
    var replies = 0
    var newTokens = 0
    var id: Tool { tool }
}

struct ToolDay: Equatable, Identifiable {
    let start: Date
    let end: Date
    let totals: [ToolTotal]   // same order as the week's totals
    var id: Date { start }
    var newTokens: Int { totals.map(\.newTokens).reduce(0, +) }
}

/// Pure rules for the By tool view, kept apart from file reading.
enum ToolRules {
    /// More rows than this are folded into "Other models".
    static let maximumRows = 4

    /// Which row a model used through OpenCode belongs to. OpenCode's
    /// "claude-agent" provider runs Claude Code, so it uses the Claude plan.
    /// Other Claude providers may be paid per use, so that isn't assumed.
    static func tool(provider: String, model: String) -> Tool {
        if provider == "claude-agent" { return .claudeInOpenCode }
        let id = model.lowercased()
        if id.contains("claude") || provider == "anthropic" {
            return Tool(name: "Claude API in OpenCode", limit: .unknown)
        }
        let families = [("deepseek", "DeepSeek"), ("gpt", "GPT"), ("gemini", "Gemini"), ("qwen", "Qwen"), ("kimi", "Kimi"),
                        ("glm", "GLM"), ("grok", "Grok"), ("minimax", "MiniMax"), ("mistral", "Mistral"), ("llama", "Llama")]
        let name = families.first { id.contains($0.0) }?.1 ?? model
        return Tool(name: name + " in OpenCode", limit: .separate)
    }

    /// Totals for a period: Claude tools first, then the rest by size.
    static func totals(_ buckets: [ToolBucket], from start: Date, to end: Date) -> [ToolTotal] {
        var byTool: [Tool: ToolTotal] = [:]
        for bucket in buckets where bucket.hour >= start && bucket.hour < end {
            byTool[bucket.tool, default: ToolTotal(tool: bucket.tool)].replies += bucket.replies
            byTool[bucket.tool, default: ToolTotal(tool: bucket.tool)].newTokens += bucket.newTokens
        }
        let fixed = [Tool.claudeCode, .claudeInOpenCode]
        var rows = fixed.compactMap { byTool[$0] }
        var rest = byTool.values.filter { !fixed.contains($0.tool) }
            .sorted { ($0.newTokens, $1.tool.name) > ($1.newTokens, $0.tool.name) }
        let room = maximumRows - rows.count
        if rest.count > room {
            let folded = rest[(room - 1)...]
            rest = Array(rest[..<(room - 1)]) + [ToolTotal(tool: .other, replies: folded.map(\.replies).reduce(0, +),
                                                           newTokens: folded.map(\.newTokens).reduce(0, +))]
        }
        rows += rest
        return rows
    }

    /// The week split into calendar days, using the week's own rows.
    static func days(_ buckets: [ToolBucket], rows: [ToolTotal], from start: Date, to end: Date,
                     calendar: Calendar = .current) -> [ToolDay] {
        let named = Set(rows.map(\.tool)).subtracting([.other])
        var days: [ToolDay] = []
        var day = calendar.startOfDay(for: start)
        while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            let from = max(day, start), to = min(next, end)
            let inDay = buckets.filter { $0.hour >= from && $0.hour < to }
            days.append(ToolDay(start: from, end: to, totals: rows.map { row in
                let mine = inDay.filter { row.tool == .other ? !named.contains($0.tool) : $0.tool == row.tool }
                return ToolTotal(tool: row.tool, replies: mine.map(\.replies).reduce(0, +),
                                 newTokens: mine.map(\.newTokens).reduce(0, +))
            }))
            day = next
        }
        return days
    }

    /// Colour position of each row. The Claude tools keep theirs even in a
    /// week when one of them wasn't used.
    static func slots(_ rows: [ToolTotal]) -> [Int] {
        var next = 2
        return rows.map { row in
            if row.tool == .claudeCode { return 0 }
            if row.tool == .claudeInOpenCode { return 1 }
            defer { next += 1 }
            return next
        }
    }

    /// A round top for the chart's scale: 1, 2 or 5 times a power of ten.
    static func roundTop(_ value: Int) -> Double {
        guard value > 0 else { return 1000 }
        let power = pow(10, floor(log10(Double(value))))
        return [1.0, 2, 5, 10].map { $0 * power }.first { $0 >= Double(value) } ?? 10 * power
    }

    /// Explains which rows don't count towards the Claude limit.
    static func note(_ rows: [ToolTotal]) -> String? {
        let names = rows.filter { $0.tool.limit == .separate }.map { $0.tool.name.replacingOccurrences(of: " in OpenCode", with: "") }
        guard !names.isEmpty else { return nil }
        return names.formatted(.list(type: .and)) + (names.count == 1 ? " doesn't" : " don't") + " use your Claude limit."
    }
}
