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

    test("amount shows what was chosen, and never swaps one for the other") {
        expectEqual(Formatting.amount(percent: 41.5, tokens: 1500, showsTokens: false), "42%")
        expectEqual(Formatting.amount(percent: 41.5, tokens: 1500, showsTokens: true), "1.5K")
        expectEqual(Formatting.amount(percent: nil, tokens: 1500, showsTokens: false), "–")
        expectEqual(Formatting.amount(percent: 41.5, tokens: nil, showsTokens: true), "–")
    }

    test("menu bar text: percentages, tokens, and signed out") {
        func text(_ s: UsageSnapshot, tokens: Bool) -> String {
            LabelRenderer.label(state: .current(s), thresholds: Thresholds(), showsTokens: tokens).title.string.trimmingCharacters(in: .whitespaces)
        }
        var s = UsageSnapshot(sessionUsedPercent: 31, sessionResetsAt: nil, weeklyUsedPercent: 42, weeklyResetsAt: nil,
                              fetchedAt: referenceNow, source: "x", sessionTokens: 5000, weeklyTokens: 2_300_000)
        expectEqual(text(s, tokens: false), "S 31%  W 42%")
        expectEqual(text(s, tokens: true), "S 5K  W 2.3M")
        s.sessionUsedPercent = nil
        s.weeklyUsedPercent = nil
        s.isLocalEstimate = true
        s.fallbackReason = .claudeCodeSignedOut
        expectEqual(text(s, tokens: false), "S –  W –")
        s.fallbackReason = nil   // chose the local estimate, no limits set
        expectEqual(text(s, tokens: false), "S 5K  W 2.3M")
    }
}
