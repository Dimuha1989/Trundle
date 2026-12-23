import Foundation

/// Colour levels for percentages, and when the menu bar label turns red.

private func snapshot(session: Double?, weekly: Double?) -> UsageSnapshot {
    UsageSnapshot(sessionUsedPercent: session, sessionResetsAt: nil,
                  weeklyUsedPercent: weekly, weeklyResetsAt: nil,
                  fetchedAt: referenceNow, source: "test")
}

func registerThresholdTests() {
    test("Thresholds.level places boundaries correctly") {
        let t = Thresholds(amber: 75, red: 90)
        expectEqual(t.level(for: 74.9), .normal)
        expectEqual(t.level(for: 75), .warning)
        expectEqual(t.level(for: 89.9), .warning)
        expectEqual(t.level(for: 90), .critical)
        expectEqual(t.level(for: nil), .unknown)
    }

    test("LabelRenderer.isAlert is true when the session is at red") {
        let state = DisplayState.current(snapshot(session: 95, weekly: 10))
        expect(LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert is true when the weekly value is at red") {
        let state = DisplayState.current(snapshot(session: 10, weekly: 91))
        expect(LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert is false when both values are below red") {
        let state = DisplayState.current(snapshot(session: 89.9, weekly: 50))
        expect(!LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert is false for missing percentages") {
        let state = DisplayState.current(snapshot(session: nil, weekly: nil))
        expect(!LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert ignores stale data with high values") {
        let state = DisplayState.stale(snapshot(session: 99, weekly: 99))
        expect(!LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert ignores unavailable data, even with a high last good value") {
        let state = DisplayState.unavailable(reason: "offline", lastGood: snapshot(session: 99, weekly: 99))
        expect(!LabelRenderer.isAlert(state: state, thresholds: Thresholds()))
    }

    test("LabelRenderer.isAlert is false while loading") {
        expect(!LabelRenderer.isAlert(state: .loading, thresholds: Thresholds()))
    }
}
