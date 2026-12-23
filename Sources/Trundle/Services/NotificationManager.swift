import Foundation
import UserNotifications

/// Which alerts the user has turned on.
struct AlertOptions: Equatable {
    var atRed = false
    var sessionReset = false
    var fastPace = false
}

struct UsageAlert: Equatable {
    /// Identifies one alert for one limit window, so it is sent at most once.
    let key: String
    let title: String
    let body: String
    /// Nil to show it now; otherwise macOS shows it at this time.
    let deliverAt: Date?
    /// End of the window; the record of the alert is dropped after this.
    let expires: Date
}

/// Decides which alerts are due. Pure so it can be unit tested.
enum AlertRules {
    /// Before this much of the week has gone, a fast pace is mostly noise.
    static let paceMinimumElapsed: TimeInterval = 24 * 3600
    static let paceMinimumUsed = 25.0
    /// Reaching 100% only just before the reset isn't worth an alert.
    static let paceMargin: TimeInterval = 12 * 3600

    static func due(snapshot s: UsageSnapshot, red: Double, options: AlertOptions, alreadySent: Set<String>) -> [UsageAlert] {
        var alerts: [UsageAlert] = []
        let now = s.fetchedAt

        // A window with no reset time can't be told apart from the next one,
        // so it never alerts (avoids repeats).
        func atRed(_ name: String, _ percent: Double?, _ resetsAt: Date?) {
            guard options.atRed, let percent, let resetsAt, percent >= red else { return }
            let countdown = Formatting.countdown(until: resetsAt, now: now) ?? "now"
            alerts.append(UsageAlert(key: key(name, resetsAt), title: "Claude \(name) limit at \(Formatting.percent(percent))",
                                     body: countdown == "now" ? "Resetting now." : "Resets in \(countdown).",
                                     deliverAt: nil, expires: resetsAt))
        }
        atRed("session", s.sessionUsedPercent, s.sessionResetsAt)
        atRed("weekly", s.weeklyUsedPercent, s.weeklyResetsAt)

        // Handed to macOS ahead of time, so it arrives on time without a refresh.
        if options.sessionReset, let percent = s.sessionUsedPercent, let resetsAt = s.sessionResetsAt,
           percent >= red, resetsAt > now {
            alerts.append(UsageAlert(key: key("session-reset", resetsAt), title: "Claude session has reset",
                                     body: "You can carry on.", deliverAt: resetsAt, expires: resetsAt))
        }

        if options.fastPace, let used = s.weeklyUsedPercent, let resetsAt = s.weeklyResetsAt, used >= paceMinimumUsed,
           HistoryWeek.length - resetsAt.timeIntervalSince(now) >= paceMinimumElapsed,
           case .reaches(let date)? = Pace.forecast(used: used, resetsAt: resetsAt, now: now),
           resetsAt.timeIntervalSince(date) >= paceMargin {
            alerts.append(UsageAlert(key: key("pace", resetsAt), title: "You may run out of Claude this week",
                                     body: "\(Formatting.percent(used)) used. \(Pace.reaches(date).text(now: now)).",
                                     deliverAt: nil, expires: resetsAt))
        }
        return alerts.filter { !alreadySent.contains($0.key) }
    }

    /// Reset times can differ slightly between reports, so round to 10 minutes.
    static func key(_ kind: String, _ resetsAt: Date) -> String {
        "\(kind)|\(Int((resetsAt.timeIntervalSince1970 / 600).rounded()))"
    }
}

@MainActor
final class NotificationManager {
    private let defaults: UserDefaults?
    private var sent: [String: Double]              // [alert key: window end]
    private static let sentKey = "sentThresholdAlerts"

    /// `defaults: nil` keeps the record in memory (mock mode).
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        sent = defaults?.dictionary(forKey: Self.sentKey) as? [String: Double] ?? [:]
    }

    /// Asks macOS for permission. Returns whether alerts may be shown.
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func process(state: DisplayState, red: Double, options: AlertOptions) {
        // Only live data may alert; stale or unavailable numbers never do.
        guard options != AlertOptions(), case .current(let snapshot) = state else { return }
        let now = Date().timeIntervalSince1970
        sent = sent.filter { $0.value > now }   // forget windows that have reset
        let due = AlertRules.due(snapshot: snapshot, red: red, options: options, alreadySent: Set(sent.keys))
        guard !due.isEmpty else { return }
        for alert in due {
            post(alert)
            sent[alert.key] = alert.expires.timeIntervalSince1970
        }
        defaults?.set(sent, forKey: Self.sentKey)
    }

    /// Withdraws session-reset alerts macOS hasn't shown yet.
    func cancelSessionResets() {
        let keys = sent.keys.filter { $0.hasPrefix("session-reset|") }
        guard !keys.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: keys)
        keys.forEach { sent[$0] = nil }
        defaults?.set(sent, forKey: Self.sentKey)
    }

    private func post(_ alert: UsageAlert) {
        let center = UNUserNotificationCenter.current()
        let isTest = defaults == nil
        let content = UNMutableNotificationContent()
        content.title = (isTest ? "Test: " : "") + alert.title
        content.body = alert.body
        content.sound = .default
        // Test alerts don't wait for the real reset, so none are left behind.
        let delay = alert.deliverAt.map { isTest ? 4 : max(1, $0.timeIntervalSinceNow) }
        let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let id = (isTest ? "test|" : "") + alert.key
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        if isTest {
            Task {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                let shown = await center.deliveredNotifications().contains { $0.request.identifier == id }
                print("\(content.title) / \(content.body): \(shown ? "delivered" : "NOT delivered")")
                fflush(stdout)
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
        }
    }
}
