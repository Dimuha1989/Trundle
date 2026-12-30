import Foundation

/// One Claude reply on this Mac, weighed by what it would cost on the API.
struct ClaudeWork: Equatable, Sendable {
    let time: Date
    let cost: Double
    var newTokens = 0
    let tool: Tool
}

/// Estimates how much of the weekly limit each tool on this Mac used. What
/// is left over is everything the Mac can't see: chats and other devices.
///
/// Claude reports one percentage for the whole plan, and how tokens turn into
/// percentages isn't published. Two assumptions fill the gap:
/// - Limits weigh models and kinds of token roughly as API prices do.
/// - The busiest stretch of Claude Code work had little else going on. That
///   stretch shows how much work makes up one percentage point.
/// Checked on 23 Dec 2026: over 7 points, every rise in the reported figure
/// matched the estimate to within the 1 point that whole numbers allow.
enum LimitSplit {
    /// Reported figures are whole numbers, so a shorter rise says too little.
    static let minimumRise = 5.0

    struct Shares: Equatable {
        let tools: [Tool: Double]
        /// Nil when the period's own total isn't known.
        let elsewhere: Double?
    }

    /// API prices in dollars per million tokens. Only the ratios matter. From
    /// platform.claude.com/docs/en/about-claude/pricing, 23 Dec 2026. Output
    /// is 5 times input, cache writes 1.25 times (2 times for an hour).
    static func cost(model: String, tokens: TokenCounts, hourlyCacheWrites: Int) -> Double {
        let latest = model.contains("5-5") || model.contains("5-6")
        let input: Double, reread: Double
        if model.contains("fable") || model.contains("mythos") {
            (input, reread) = (8, 0.2)
        } else if model.contains("opus") {
            (input, reread) = latest ? (4, 0.2) : (5, 0.5)
        } else if model.contains("sonnet") {
            (input, reread) = latest ? (2, 0.1) : (2, 0.2)
        } else if model.contains("haiku") {
            let long = tokens.input + tokens.cacheCreation + tokens.cacheRead > 100_000
            (input, reread) = !latest ? (1, 0.1) : long ? (0.5, 0.05) : (0.1, 0.01)
        } else {
            return 0
        }
        let hourly = min(max(hourlyCacheWrites, 0), tokens.cacheCreation)
        let weighed = Double(tokens.input) + 5 * Double(tokens.output)
            + 1.25 * Double(tokens.cacheCreation - hourly) + 2 * Double(hourly)
        return (weighed * input + Double(tokens.cacheRead) * reread) / 1_000_000
    }

    /// How much work makes up one point of the weekly limit, or nil until
    /// there is a long enough rise to learn from.
    ///
    /// Anything else going on makes a stretch look like less work per point,
    /// so the best stretch is the one with the most. Adding 1 to its rise
    /// allows for rounding and favours longer, more certain stretches.
    static func costPerPoint(_ weeks: [HistoryWeek], work: [ClaudeWork]) -> Double? {
        let sorted = work.sorted { $0.time < $1.time }
        var running = [0.0]
        for item in sorted { running.append(running[running.count - 1] + item.cost) }
        func total(until time: Date) -> Double {
            var low = 0, high = sorted.count
            while low < high {
                let middle = (low + high) / 2
                if sorted[middle].time <= time { low = middle + 1 } else { high = middle }
            }
            return running[low]
        }

        var best: (floor: Double, estimate: Double)?
        for week in weeks {
            let totals = week.samples.map { total(until: $0.time) }
            for first in week.samples.indices {
                for last in week.samples.indices.dropFirst(first + 1) {
                    // A drop means the limit was reset part-way.
                    if week.samples[last].weekly < week.samples[last - 1].weekly { break }
                    let rise = week.samples[last].weekly - week.samples[first].weekly
                    guard rise >= minimumRise else { continue }
                    let done = totals[last] - totals[first]
                    if done > 0, done / (rise + 1) > best?.floor ?? 0 {
                        best = (done / (rise + 1), done / rise)
                    }
                }
            }
        }
        return best?.estimate
    }

    /// Each tool's points between two times. `used` is the reported total for
    /// the same period; the estimates are scaled down if they overshoot it.
    static func shares(_ work: [ClaudeWork], from start: Date, to end: Date, used: Double?, costPerPoint: Double) -> Shares {
        guard costPerPoint > 0 else { return Shares(tools: [:], elsewhere: nil) }
        var tools: [Tool: Double] = [:]
        for item in work where item.time >= start && item.time < end {
            tools[item.tool, default: 0] += item.cost / costPerPoint
        }
        guard let used else { return Shares(tools: tools, elsewhere: nil) }
        let sum = tools.values.reduce(0, +)
        if sum > used, sum > 0 { tools = tools.mapValues { $0 * used / sum } }
        return Shares(tools: tools, elsewhere: max(0, used - sum))
    }

    static func text(_ points: Double) -> String {
        points <= 0 ? "0%" : points < 0.5 ? "<1%" : "~" + Formatting.percent(points)
    }
}
