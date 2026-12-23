import Foundation

/// Countdown, percent, token and amount strings shown in the menu bar and popover.

func registerFormattingTests() {
    test("countdown is nil when the reset time is unknown") {
        expectEqual(Formatting.countdown(until: nil, now: referenceNow), nil)
    }

    test("countdown says now when the reset time is equal to or in the past") {
        expectEqual(Formatting.countdown(until: referenceNow, now: referenceNow), "now")
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(-10), now: referenceNow), "now")
    }

    test("countdown shows <1m under a minute") {
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(30), now: referenceNow), "<1m")
    }

    test("countdown rounds a fractional second up, so 59.2 s shows 1m") {
        // The code takes ceil(seconds), so 59.2 s becomes 60 s and reads "1m".
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(59.2), now: referenceNow), "1m")
    }

    test("countdown shows minutes at 60 s and 59m 30s rounds to 59m") {
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(60), now: referenceNow), "1m")
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(59 * 60 + 30), now: referenceNow), "59m")
    }

    test("countdown shows hours and minutes") {
        let t = referenceNow.addingTimeInterval(2 * 3600 + 17 * 60)
        expectEqual(Formatting.countdown(until: t, now: referenceNow), "2h 17m")
    }

    test("countdown at exactly one hour shows 1h 0m") {
        expectEqual(Formatting.countdown(until: referenceNow.addingTimeInterval(3600), now: referenceNow), "1h 0m")
    }

    test("countdown shows days and hours") {
        let t = referenceNow.addingTimeInterval(3 * 86_400 + 5 * 3600)
        expectEqual(Formatting.countdown(until: t, now: referenceNow), "3d 5h")
    }

    test("percent shows an en dash for nil") {
        expectEqual(Formatting.percent(nil), "–")
    }

    test("percent rounds to a whole number") {
        expectEqual(Formatting.percent(41.5), "42%")
        expectEqual(Formatting.percent(41.4), "41%")
        expectEqual(Formatting.percent(0), "0%")
        expectEqual(Formatting.percent(100), "100%")
    }

    test("tokens formats small counts as plain numbers") {
        expectEqual(Formatting.tokens(0), "0")
        expectEqual(Formatting.tokens(999), "999")
    }

    test("tokens formats thousands, millions and billions") {
        expectEqual(Formatting.tokens(1000), "1K")
        expectEqual(Formatting.tokens(1500), "1.5K")
        expectEqual(Formatting.tokens(12_345), "12K")
        expectEqual(Formatting.tokens(1_000_000), "1M")
        expectEqual(Formatting.tokens(2_500_000_000), "2.5B")
    }

    test("tokens steps up a unit instead of printing 1000 of one") {
        expectEqual(Formatting.tokens(999_499), "999K")
        expectEqual(Formatting.tokens(999_999), "1M")
        expectEqual(Formatting.tokens(999_999_999), "1B")
        expectEqual(Formatting.tokens(9_960), "10K")
        expectEqual(Formatting.tokens(139_979_393), "140M")
        expectEqual(Formatting.tokens(5_000_000_000_000), "5000B")
    }

    test("amount prefers the percentage when there is one") {
        expectEqual(Formatting.amount(percent: 41.5, tokens: 5), "42%")
        expectEqual(Formatting.amount(percent: 0, tokens: 5), "0%")
    }

    test("amount uses compact tokens when there is no percentage") {
        expectEqual(Formatting.amount(percent: nil, tokens: 1500), "1.5K")
    }

    test("amount shows an en dash when there is neither") {
        expectEqual(Formatting.amount(percent: nil, tokens: nil), "–")
    }
}
