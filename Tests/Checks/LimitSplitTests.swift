import Foundation

func registerLimitSplitTests() {
    let hour = 3600.0
    let end = referenceNow.addingTimeInterval(3 * 86_400)
    let start = end.addingTimeInterval(-HistoryWeek.length)

    /// An invented week where the truth is known: Claude Code uses `code`
    /// points an hour and everything else `other`, at 4.5 dollars a point.
    /// Readings are whole numbers every 5 minutes, as in real life.
    func simulate(hours: Int, code: (Int) -> Double, other: (Int) -> Double) -> (week: HistoryWeek, work: [ClaudeWork], code: Double, other: Double) {
        var samples: [HistorySample] = [], work: [ClaudeWork] = []
        var codeTotal = 0.0, otherTotal = 0.0
        for step in 0..<(hours * 12) {
            let time = start.addingTimeInterval(Double(step) * 300)
            let c = code(step / 12) / 12, o = other(step / 12) / 12
            codeTotal += c
            otherTotal += o
            if c > 0 { work.append(ClaudeWork(time: time, cost: c * 4.5, tool: step % 4 == 0 ? .claudeInOpenCode : .claudeCode)) }
            let reading = (codeTotal + otherTotal).rounded(.down)
            if samples.last?.weekly != reading { samples.append(HistorySample(time: time, weekly: reading, resetsAt: end)) }
        }
        return (HistoryWeek(end: end, samples: samples), work, codeTotal, otherTotal)
    }

    func check(_ s: (week: HistoryWeek, work: [ClaudeWork], code: Double, other: Double), within: Double) throws {
        let rate = try require(LimitSplit.costPerPoint([s.week], work: s.work))
        let shares = LimitSplit.shares(s.work, from: start, to: end, used: s.week.samples.last?.weekly, costPerPoint: rate)
        let found = shares.tools.values.reduce(0, +), elsewhere = try require(shares.elsewhere)
        expect(abs(found - s.code) <= within, "code: true \(s.code), estimated \(found)")
        expect(abs(elsewhere - s.other) <= within + 1, "other: true \(s.other), estimated \(elsewhere)")
    }

    test("split: chat on some days, Code on others") {
        try check(simulate(hours: 72, code: { $0 >= 48 && $0 < 56 ? 3 : 0 }, other: { $0 < 40 ? 0.7 : 0 }), within: 3)
    }
    test("split: chat and Code side by side, with some Code on its own") {
        try check(simulate(hours: 80, code: { $0 % 8 < 3 ? 2 : 0 }, other: { $0 < 60 && $0 % 8 == 1 ? 1.5 : 0 }), within: 4)
    }
    test("split: Code only leaves almost nothing for chat") {
        try check(simulate(hours: 60, code: { _ in 1 }, other: { _ in 0 }), within: 2)
    }
    test("split: waits for a rise of 5 points with Code at work") {
        let little = simulate(hours: 10, code: { $0 < 4 ? 1 : 0 }, other: { _ in 0 })
        expect(LimitSplit.costPerPoint([little.week], work: little.work) == nil)
        let chat = simulate(hours: 60, code: { _ in 0 }, other: { _ in 1 })
        expect(LimitSplit.costPerPoint([chat.week], work: chat.work) == nil)
        expect(LimitSplit.costPerPoint([], work: []) == nil)
    }
    test("split: a limit reset part-way isn't mistaken for a rise") {
        let readings = [(0.0, 50.0), (1, 53), (2, 0), (3, 4)]
        let week = HistoryWeek(end: end, samples: readings.map { HistorySample(time: start.addingTimeInterval($0.0 * hour), weekly: $0.1, resetsAt: end) })
        let work = [ClaudeWork(time: start.addingTimeInterval(1.5 * hour), cost: 100, tool: .claudeCode)]
        expect(LimitSplit.costPerPoint([week], work: work) == nil)
    }
    test("split: estimates never add up to more than was used") {
        let work = [ClaudeWork(time: start, cost: 30, tool: .claudeCode), ClaudeWork(time: start, cost: 10, tool: .claudeInOpenCode)]
        let shares = LimitSplit.shares(work, from: start, to: end, used: 20, costPerPoint: 1)
        expectEqual(shares.tools, [.claudeCode: 15, .claudeInOpenCode: 5])
        expectEqual(shares.elsewhere, 0)
        expect(LimitSplit.shares(work, from: start, to: end, used: nil, costPerPoint: 1).elsewhere == nil)
    }
    test("split: prices for each model and kind of token") {
        let million = TokenCounts(input: 1_000_000, output: 1_000_000, cacheCreation: 2_000_000, cacheRead: 1_000_000)
        func cost(_ model: String) -> Double { (LimitSplit.cost(model: model, tokens: million, hourlyCacheWrites: 1_000_000) * 100).rounded() / 100 }
        expectEqual(cost("claude-opus-5-6"), 4 + 20 + 5 + 8 + 0.2)
        expectEqual(cost("claude-opus-5"), 5 + 25 + 6.25 + 10 + 0.5)
        expectEqual(cost("claude-sonnet-5-6"), 2 + 10 + 2.5 + 4 + 0.1)
        expectEqual(cost("claude-fable-5-2"), 8 + 40 + 10 + 16 + 0.2)
        expectEqual(cost("<synthetic>"), 0)
        let short = TokenCounts(input: 10_000, output: 0, cacheCreation: 0, cacheRead: 0)
        expect(abs(LimitSplit.cost(model: "claude-haiku-5-5", tokens: short, hourlyCacheWrites: 0) - 0.001) < 1e-9)
    }
    test("split: wording") {
        expectEqual([0, 0.2, 10.8].map(LimitSplit.text), ["0%", "<1%", "~11%"])
    }
}
