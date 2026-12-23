import Foundation

/// Refresh back-off delays, and the once-per-window threshold alert logic.

private let alertBucketStart: Double = 1_794_412_800   // 2026-11-11T16:00:00Z, a 10-minute bucket edge

private let atRedOnly = AlertOptions(atRed: true)

private func alertSnapshot(session: Double?, sessionReset: Date?, weekly: Double?, weeklyReset: Date?) -> UsageSnapshot {
    UsageSnapshot(sessionUsedPercent: session, sessionResetsAt: sessionReset,
                  weeklyUsedPercent: weekly, weeklyResetsAt: weeklyReset,
                  fetchedAt: referenceNow, source: "test")
}

func registerSchedulerAlertTests() {
    // MARK: RefreshScheduler.nextDelay

    test("nextDelay is the normal interval with no failures") {
        expectEqual(RefreshScheduler.nextDelay(interval: 300, failures: 0), 300)
    }

    test("nextDelay doubles for each consecutive failure") {
        expectEqual(RefreshScheduler.nextDelay(interval: 60, failures: 1), 120)
        expectEqual(RefreshScheduler.nextDelay(interval: 60, failures: 2), 240)
        expectEqual(RefreshScheduler.nextDelay(interval: 60, failures: 3), 480)
        expectEqual(RefreshScheduler.nextDelay(interval: 300, failures: 1), 600)
    }

    test("nextDelay is capped at 30 minutes") {
        expectEqual(RefreshScheduler.nextDelay(interval: 300, failures: 3), RefreshScheduler.maxBackoff)
        expectEqual(RefreshScheduler.nextDelay(interval: 300, failures: 10), 30 * 60)
        expectEqual(RefreshScheduler.nextDelay(interval: 300, failures: 20), 30 * 60)
    }

    test("nextDelay is never shorter than a 30 minute interval") {
        expectEqual(RefreshScheduler.nextDelay(interval: 1800, failures: 0), 1800)
        expectEqual(RefreshScheduler.nextDelay(interval: 1800, failures: 1), 1800)
        expectEqual(RefreshScheduler.nextDelay(interval: 1800, failures: 5), 1800)
    }

    test("nextDelay handles very large failure counts without overflow") {
        expectEqual(RefreshScheduler.nextDelay(interval: 60, failures: 1_000_000), 30 * 60)
        expectEqual(RefreshScheduler.nextDelay(interval: 60, failures: Int.max), 30 * 60)
    }

    // MARK: AlertRules.due

    test("no alert is due below the red threshold") {
        let s = alertSnapshot(session: 50, sessionReset: referenceNow, weekly: 60, weeklyReset: referenceNow)
        expectEqual(AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: []).count, 0)
    }

    test("a session at red gives one session alert") {
        let reset = Date(timeIntervalSince1970: alertBucketStart)
        let s = alertSnapshot(session: 95, sessionReset: reset, weekly: 10, weeklyReset: reset)
        let due = AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: [])
        expectEqual(due.count, 1)
        expectEqual(due.first?.title, "Claude session limit at 95%")
        expectEqual(due.first?.expires, reset)
        expectEqual(due.first?.key, "session|2990688")
    }

    test("both windows at red give two alerts") {
        let reset = Date(timeIntervalSince1970: alertBucketStart)
        let weeklyReset = reset.addingTimeInterval(3 * 86_400)
        let s = alertSnapshot(session: 95, sessionReset: reset, weekly: 91, weeklyReset: weeklyReset)
        let due = AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: [])
        expectEqual(due.map(\.title), ["Claude session limit at 95%", "Claude weekly limit at 91%"])
    }

    test("an already-sent key gives no alert") {
        let reset = Date(timeIntervalSince1970: alertBucketStart)
        let s = alertSnapshot(session: 95, sessionReset: reset, weekly: 10, weeklyReset: reset)
        let sent: Set<String> = [AlertRules.key("session", reset)]
        expectEqual(AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: sent).count, 0)
    }

    test("reset times 0.6 s apart share one alert key") {
        let a = Date(timeIntervalSince1970: alertBucketStart)
        let b = a.addingTimeInterval(0.6)
        expectEqual(AlertRules.key("session", a),
                    AlertRules.key("session", b))

        let s = alertSnapshot(session: 95, sessionReset: b, weekly: 10, weeklyReset: b)
        let sent: Set<String> = [AlertRules.key("session", a)]
        expectEqual(AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: sent).count, 0)
    }

    test("the next window, five hours later, alerts again") {
        let first = Date(timeIntervalSince1970: alertBucketStart)
        let next = first.addingTimeInterval(5 * 3600)
        expect(AlertRules.key("session", first)
               != AlertRules.key("session", next))

        let s = alertSnapshot(session: 95, sessionReset: next, weekly: 10, weeklyReset: next)
        let sent: Set<String> = [AlertRules.key("session", first)]
        let due = AlertRules.due(snapshot: s, red: 90, options: atRedOnly, alreadySent: sent)
        expectEqual(due.count, 1)
        expectEqual(due.first?.key, AlertRules.key("session", next))
    }

    test("no alert when the reset time is missing") {
        let noReset = alertSnapshot(session: 99, sessionReset: nil, weekly: 99, weeklyReset: nil)
        expectEqual(AlertRules.due(snapshot: noReset, red: 90, options: atRedOnly, alreadySent: []).count, 0)
    }

    test("no alert when the percentage is missing") {
        let reset = Date(timeIntervalSince1970: alertBucketStart)
        let noPercent = alertSnapshot(session: nil, sessionReset: reset, weekly: nil, weeklyReset: reset)
        expectEqual(AlertRules.due(snapshot: noPercent, red: 90, options: atRedOnly, alreadySent: []).count, 0)
    }

    test("AlertRules.key uses the window name and a 10-minute bucket") {
        let reset = Date(timeIntervalSince1970: alertBucketStart)
        expectEqual(AlertRules.key("session", reset), "session|2990688")
        expectEqual(AlertRules.key("weekly", reset), "weekly|2990688")
    }

    // MARK: Session reset and fast pace alerts

    let sessionEnd = referenceNow.addingTimeInterval(3600)
    func weekSnapshot(_ used: Double, daysIn: Double) -> UsageSnapshot {
        alertSnapshot(session: 10, sessionReset: sessionEnd, weekly: used,
                      weeklyReset: referenceNow.addingTimeInterval((7 - daysIn) * 86_400))
    }
    func due(_ s: UsageSnapshot, _ options: AlertOptions, sent: Set<String> = []) -> [UsageAlert] {
        AlertRules.due(snapshot: s, red: 90, options: options, alreadySent: sent)
    }

    test("a used-up session schedules one alert for its reset") {
        let s = alertSnapshot(session: 92, sessionReset: sessionEnd, weekly: 10, weeklyReset: nil)
        let alerts = due(s, AlertOptions(sessionReset: true))
        expectEqual(alerts.map(\.deliverAt), [sessionEnd])
        expectEqual(due(s, AlertOptions(sessionReset: true), sent: Set(alerts.map(\.key))).count, 0)
    }
    test("a session below red, or already past its reset, schedules nothing") {
        expectEqual(due(alertSnapshot(session: 60, sessionReset: sessionEnd, weekly: nil, weeklyReset: nil), AlertOptions(sessionReset: true)).count, 0)
        expectEqual(due(alertSnapshot(session: 95, sessionReset: referenceNow, weekly: nil, weeklyReset: nil), AlertOptions(sessionReset: true)).count, 0)
    }
    test("a fast week alerts once") {
        let s = weekSnapshot(60, daysIn: 2)
        let alerts = due(s, AlertOptions(fastPace: true))
        expectEqual(alerts.count, 1)
        expectEqual(due(s, AlertOptions(fastPace: true), sent: Set(alerts.map(\.key))).count, 0)
    }
    test("no pace alert early on, at low usage, on an even pace, or just before the reset") {
        expectEqual(due(weekSnapshot(60, daysIn: 0.9), AlertOptions(fastPace: true)).count, 0)
        expectEqual(due(weekSnapshot(24, daysIn: 1.1), AlertOptions(fastPace: true)).count, 0)
        expectEqual(due(weekSnapshot(50, daysIn: 3.5), AlertOptions(fastPace: true)).count, 0)
        expectEqual(due(weekSnapshot(90, daysIn: 6.1), AlertOptions(fastPace: true)).count, 0)
    }
    test("alerts that are switched off are never due") {
        expectEqual(due(alertSnapshot(session: 99, sessionReset: sessionEnd, weekly: 99, weeklyReset: referenceNow.addingTimeInterval(3 * 86_400)), AlertOptions()).count, 0)
    }
}
