import Foundation

/// DisplayState.make decides what the UI shows from the latest snapshot and error.

private let interval: TimeInterval = 300

private func snap(fetchedAgo seconds: TimeInterval = 0, session: Double? = 42) -> UsageSnapshot {
    UsageSnapshot(sessionUsedPercent: session, sessionResetsAt: nil,
                  weeklyUsedPercent: 18, weeklyResetsAt: nil,
                  fetchedAt: referenceNow.addingTimeInterval(-seconds), source: "test")
}

func registerDisplayStateTests() {
    test("DisplayState.make is loading with no snapshot and no error") {
        let state = DisplayState.make(snapshot: nil, error: nil, now: referenceNow, refreshInterval: interval)
        expectEqual(state, .loading)
    }

    test("DisplayState.make is unavailable when there is an error and no snapshot") {
        let state = DisplayState.make(snapshot: nil, error: "boom", now: referenceNow, refreshInterval: interval)
        expectEqual(state, .unavailable(reason: "boom", lastGood: nil))
    }

    test("DisplayState.make keeps the last good snapshot alongside an error") {
        let good = snap(fetchedAgo: 60)
        let state = DisplayState.make(snapshot: good, error: "boom", now: referenceNow, refreshInterval: interval)
        expectEqual(state, .unavailable(reason: "boom", lastGood: good))
    }

    test("DisplayState.make is current for a fresh snapshot") {
        let good = snap(fetchedAgo: 60)
        expectEqual(DisplayState.make(snapshot: good, error: nil, now: referenceNow, refreshInterval: interval),
                    .current(good))
    }

    test("DisplayState.make is still current at exactly two intervals old") {
        let good = snap(fetchedAgo: 2 * interval)
        expectEqual(DisplayState.make(snapshot: good, error: nil, now: referenceNow, refreshInterval: interval),
                    .current(good))
    }

    test("DisplayState.make is stale just over two intervals old") {
        let old = snap(fetchedAgo: 2 * interval + 1)
        expectEqual(DisplayState.make(snapshot: old, error: nil, now: referenceNow, refreshInterval: interval),
                    .stale(old))
    }

    test("DisplayState.isMuted is false only when current") {
        let s = snap()
        expect(!DisplayState.current(s).isMuted)
        expect(DisplayState.loading.isMuted)
        expect(DisplayState.stale(s).isMuted)
        expect(DisplayState.unavailable(reason: "x", lastGood: s).isMuted)
        expect(DisplayState.unavailable(reason: "x", lastGood: nil).isMuted)
    }

    test("DisplayState.snapshot returns the snapshot for every state that has one") {
        let s = snap()
        expectEqual(DisplayState.loading.snapshot, nil)
        expectEqual(DisplayState.current(s).snapshot, s)
        expectEqual(DisplayState.stale(s).snapshot, s)
        expectEqual(DisplayState.unavailable(reason: "x", lastGood: s).snapshot, s)
        expectEqual(DisplayState.unavailable(reason: "x", lastGood: nil).snapshot, nil)
    }
}
