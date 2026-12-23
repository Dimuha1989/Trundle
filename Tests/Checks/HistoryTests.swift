import Foundation

func registerHistoryTests() {
    let reset = referenceNow.addingTimeInterval(86_400)
    func snap(_ weekly: Double?, at offset: TimeInterval = 0, resets: Date? = nil, local: Bool = false) -> UsageSnapshot {
        UsageSnapshot(sessionUsedPercent: 1, sessionResetsAt: nil, weeklyUsedPercent: weekly, weeklyResetsAt: resets ?? reset,
                      fetchedAt: referenceNow.addingTimeInterval(offset), source: "Claude Code", isLocalEstimate: local)
    }

    test("history stores a first reading") {
        expectEqual(HistoryRules.sample(from: snap(39), after: nil)?.weekly, 39)
    }
    test("history skips unchanged readings within an hour, then keeps one") {
        let first = try require(HistoryRules.sample(from: snap(39), after: nil))
        expect(HistoryRules.sample(from: snap(39, at: 300), after: first) == nil)
        expect(HistoryRules.sample(from: snap(39, at: 3600), after: first) != nil)
        expect(HistoryRules.sample(from: snap(40, at: 300), after: first) != nil)
    }
    test("history never stores local estimates or missing values") {
        expect(HistoryRules.sample(from: snap(39, local: true), after: nil) == nil)
        expect(HistoryRules.sample(from: snap(nil), after: nil) == nil)
    }
    test("history keeps one week together when the reset time wobbles") {
        let a = try require(HistoryRules.sample(from: snap(10, resets: reset.addingTimeInterval(-0.25)), after: nil))
        let b = try require(HistoryRules.sample(from: snap(12, at: 300, resets: reset.addingTimeInterval(0.4)), after: a))
        expectEqual(HistoryRules.weeks([a, b]).count, 1)
    }
    test("history starts a new week after the reset, newest first") {
        let a = try require(HistoryRules.sample(from: snap(80), after: nil))
        let b = try require(HistoryRules.sample(from: snap(1, at: 90_000, resets: reset.addingTimeInterval(HistoryWeek.length)), after: a))
        let weeks = HistoryRules.weeks([a, b])
        expectEqual(weeks.map { $0.samples.map(\.weekly) }, [[1], [80]])
        expectEqual(weeks[0].start, weeks[1].end)
    }
    test("history round-trips and skips broken lines") {
        let a = try require(HistoryRules.sample(from: snap(39), after: nil))
        expectEqual(HistoryRules.decode(Data("not json\n".utf8) + HistoryRules.encode([a]) + Data("{\"time\":".utf8)), [a])
    }
    test("history nearest reading for hover") {
        let a = HistorySample(time: referenceNow, weekly: 1, resetsAt: reset)
        let b = HistorySample(time: referenceNow.addingTimeInterval(1000), weekly: 2, resetsAt: reset)
        expectEqual(HistoryWeek(end: reset, samples: [a, b]).nearest(to: referenceNow.addingTimeInterval(700))?.weekly, 2)
    }
    test("history survives a restart and drops readings past retention") {
        let file = try makeTempDirectory().appendingPathComponent("sub/history.jsonl")
        let now = Date()
        @Sendable func live(_ w: Double, _ t: Date) -> UsageSnapshot {
            UsageSnapshot(sessionUsedPercent: nil, sessionResetsAt: nil, weeklyUsedPercent: w, weeklyResetsAt: now.addingTimeInterval(86_400), fetchedAt: t, source: "Claude Code")
        }
        await MainActor.run {
            let store = HistoryStore(file: file)
            store.record(live(70, now.addingTimeInterval(-HistoryRules.retention - 86_400)))
            store.record(live(5, now)); store.record(live(6, now.addingTimeInterval(60)))
            expectEqual(HistoryStore(file: file).weeks.map { $0.samples.map(\.weekly) }, [[5, 6]])
        }
        expectEqual(HistoryRules.decode(try Data(contentsOf: file)).count, 2)
    }

    // Per-day usage. UTC calendar; the week runs Sat 16:00 to Sat 16:00.
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let calendar = utc
    let end = Date(timeIntervalSince1970: 1_798_300_800)   // 2026-12-26T16:00:00Z
    let start = end.addingTimeInterval(-HistoryWeek.length)
    func days(_ readings: [(hours: Double, percent: Double)]) -> [DayUsage] {
        HistoryRules.days(HistoryWeek(end: end, samples: readings.map {
            HistorySample(time: start.addingTimeInterval($0.hours * 3600), weekly: $0.percent, resetsAt: end)
        }), calendar: calendar)
    }
    func hourly(_ range: ClosedRange<Int>, _ percent: (Int) -> Double) -> [(hours: Double, percent: Double)] {
        range.map { (Double($0), percent($0)) }
    }

    test("days split a fully recorded week at midnight and add up to the total") {
        let week = days(hourly(1...167) { Double($0) / 2 })
        expectEqual(week.count, 8)   // part of Saturday, six full days, part of Saturday
        expectEqual(week.map(\.quality), Array(repeating: .exact, count: 8))
        expect(abs(week[0].used - 4) < 0.001 && abs(week[1].used - 12) < 0.001, "\(week.map(\.used))")
        expect(abs(week.map(\.used).reduce(0, +) - 83.5) < 0.001)
    }
    test("days stop at the last reading") {
        expectEqual(days(hourly(1...10) { Double($0) }).count, 2)
    }
    test("days don't guess usage from before recording started") {
        let week = days([(92.5, 41), (93, 42)])   // first reading on Wednesday
        expectEqual(week.map(\.quality), [.unknown, .unknown, .unknown, .unknown, .atLeast])
        expect(abs(week[4].used - 1) < 0.001)
    }
    test("days spread an overnight gap and mark it as an estimate") {
        let week = days([(1, 0), (4, 10), (12, 18)])   // 20:00 to 04:00
        expectEqual(week.map(\.quality), [.estimated, .estimated])
        expect(abs(week[0].used - 14) < 0.001 && abs(week[1].used - 4) < 0.001)
    }
    test("days treat a quiet overnight gap as exact") {
        expectEqual(days([(1, 0), (4, 10), (12, 10)]).map(\.quality), [.exact, .exact])
    }
    test("days count a mid-week drop as no usage") {
        expect(abs(days([(1, 5), (2, 0), (3, 2)])[0].used - 7) < 0.001)
    }
    test("days survive a clock change") {
        var london = calendar
        london.timeZone = TimeZone(identifier: "Europe/London")!
        let end = Date(timeIntervalSince1970: 1_792_857_600)   // week containing 25 Oct 2026
        let samples = (1...167).map { HistorySample(time: end.addingTimeInterval(-HistoryWeek.length + Double($0) * 3600), weekly: Double($0) / 2, resetsAt: end) }
        for shift in [0.0, 1] {
            let e = end.addingTimeInterval(shift * HistoryWeek.length)
            let week = HistoryWeek(end: e, samples: samples.map { HistorySample(time: $0.time.addingTimeInterval(shift * HistoryWeek.length), weekly: $0.weekly, resetsAt: e) })
            expect(abs(HistoryRules.days(week, calendar: london).map(\.used).reduce(0, +) - 83.5) < 0.001)
        }
    }
    test("day wording says when a figure isn't complete") {
        func day(_ used: Double, _ quality: DayUsage.Quality) -> String { DayText.amount(DayUsage(start: start, end: end, used: used, quality: quality)) }
        expectEqual([day(12, .exact), day(0.2, .exact), day(0, .exact), day(7, .estimated), day(3, .atLeast), day(0, .atLeast), day(0, .unknown)],
                    ["12%", "under 1%", "0%", "about 7%", "at least 3%", "partly recorded", "not recorded"])
        expectEqual(DayText.sentence(DayUsage(start: start, end: end, used: 3, quality: .atLeast)), "at least 3% of weekly limit")
        expectEqual(DayText.sentence(DayUsage(start: start, end: end, used: 0, quality: .atLeast)), "partly recorded")
    }
}
