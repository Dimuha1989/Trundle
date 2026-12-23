import Foundation

func registerInsightTests() {
    let day = 86_400.0
    func forecast(_ used: Double?, daysIn: Double) -> Pace? {
        Pace.forecast(used: used, resetsAt: referenceNow.addingTimeInterval((7 - daysIn) * day), now: referenceNow)
    }

    test("pace projects the end of the week from the average so far") {
        expectEqual(forecast(35, daysIn: 3.5), .finishes(70))
    }
    test("pace gives the time 100% would be reached") {
        expectEqual(forecast(50, daysIn: 2), .reaches(referenceNow.addingTimeInterval(2 * day)))
    }
    test("pace waits half a day, and needs usage and a reset time") {
        expect(forecast(10, daysIn: 0.4) == nil)
        expect(forecast(10, daysIn: 0.6) != nil)
        expect(forecast(0, daysIn: 3) == nil)
        expect(forecast(nil, daysIn: 3) == nil)
        expect(Pace.forecast(used: 50, resetsAt: nil, now: referenceNow) == nil)
        expect(forecast(50, daysIn: 8) == nil)   // reset already passed
    }
    test("pace says when the limit is reached") {
        expectEqual(forecast(100, daysIn: 0.1), .reached)
    }
    test("pace wording") {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func text(_ pace: Pace) -> String { pace.text(now: referenceNow, calendar: utc, locale: Locale(identifier: "en_GB")) }
        expectEqual(text(.finishes(70.4)), "On track to finish the week at about 70%")
        expectEqual(text(.reaches(referenceNow.addingTimeInterval(2 * day + 1700))), "At this pace you'll reach 100% around 16:00 on Friday")
        expectEqual(text(.reaches(referenceNow.addingTimeInterval(3 * 3600))), "At this pace you'll reach 100% around 19:00 today")
    }

    // Two weeks of hourly readings: 1 point every 2 hours, then every 3.
    let thisEnd = HistoryRules.windowEnd(referenceNow.addingTimeInterval(3 * day))
    func week(endingAt end: Date, hours: Int, perHour: Double) -> HistoryWeek {
        HistoryWeek(end: end, samples: (0...hours).map {
            HistorySample(time: end.addingTimeInterval(-HistoryWeek.length + Double($0) * 3600), weekly: Double($0) * perHour, resetsAt: end)
        })
    }
    let last = week(endingAt: thisEnd.addingTimeInterval(-HistoryWeek.length), hours: 168, perHour: 0.5)
    let this = week(endingAt: thisEnd, hours: 96, perHour: 0.25)

    test("comparison uses the same point last week") {
        expectEqual(HistoryRules.comparison(this, in: [this, last], now: referenceNow), "24 points less than this time last week")
    }
    test("comparison uses final totals once the week is over") {
        let full = week(endingAt: thisEnd, hours: 168, perHour: 0.25)
        expectEqual(HistoryRules.comparison(full, in: [full, last], now: thisEnd.addingTimeInterval(day)), "42 points less than the week before")
    }
    test("comparison wording for equal and one point") {
        let same = week(endingAt: thisEnd, hours: 96, perHour: 0.5)
        expectEqual(HistoryRules.comparison(same, in: [same, last], now: referenceNow), "Same as this time last week")
        let one = week(endingAt: thisEnd, hours: 96, perHour: 49.0 / 96)
        expectEqual(HistoryRules.comparison(one, in: [one, last], now: referenceNow), "1 point more than this time last week")
    }
    test("no comparison without the week before, or when it wasn't recorded then") {
        expect(HistoryRules.comparison(this, in: [this], now: referenceNow) == nil)
        let short = week(endingAt: last.end, hours: 20, perHour: 0.5)
        expect(HistoryRules.comparison(this, in: [this, short], now: referenceNow) == nil)
        let older = week(endingAt: last.start, hours: 168, perHour: 0.5)
        expect(HistoryRules.comparison(this, in: [this, older], now: referenceNow) == nil)
    }
    test("busiest day needs at least two days of usage") {
        func d(_ n: Double, _ used: Double, _ q: DayUsage.Quality = .exact) -> DayUsage {
            DayUsage(start: referenceNow.addingTimeInterval(n * day), end: referenceNow.addingTimeInterval((n + 1) * day), used: used, quality: q)
        }
        expect(HistoryRules.busiest([d(0, 5)]) == nil)
        expect(HistoryRules.busiest([d(0, 5), d(1, 0)]) == nil)
        expectEqual(HistoryRules.busiest([d(0, 5), d(1, 12), d(2, 3)])?.used, 12)
    }
}
