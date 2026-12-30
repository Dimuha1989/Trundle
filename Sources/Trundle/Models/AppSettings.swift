import Foundation

enum ProviderMode: String, CaseIterable, Identifiable {
    case auto, claudeCode, local
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto (recommended)"
        case .claudeCode: return "Claude Code"
        case .local: return "Local log estimate"
        }
    }
    var explanation: String {
        switch self {
        case .auto: return "Asks Claude Code for your limits. If it can't answer, estimates from its logs instead."
        case .claudeCode: return "Asks Claude Code for your limits, using its own sign-in. Needs Claude Code installed and a Pro or Max plan."
        case .local: return "Adds up tokens in Claude Code's logs. Makes no requests, but can't know your real limits."
        }
    }
}

/// Preferences, stored in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let providerMode = "providerMode"
        static let refreshMinutes = "refreshMinutes"
        static let amber = "amberThreshold"
        static let red = "redThreshold"
        static let sessionTokenLimit = "localSessionTokenLimit"
        static let weeklyTokenLimit = "localWeeklyTokenLimit"
        static let notifications = "notifyAtRed"
        static let showsTokens = "showsTokens"
        static let notifyReset = "notifySessionReset"
        static let notifyPace = "notifyFastPace"
    }

    static let refreshRange = 1...30

    private let defaults: UserDefaults

    @Published var providerMode: ProviderMode {
        didSet { defaults.set(providerMode.rawValue, forKey: Key.providerMode) }
    }
    @Published var refreshMinutes: Int {
        didSet { defaults.set(refreshMinutes, forKey: Key.refreshMinutes) }
    }
    @Published var amberThreshold: Double {
        didSet {
            defaults.set(amberThreshold, forKey: Key.amber)
            if redThreshold <= amberThreshold { redThreshold = min(100, amberThreshold + 5) }
        }
    }
    @Published var redThreshold: Double {
        didSet {
            defaults.set(redThreshold, forKey: Key.red)
            if amberThreshold >= redThreshold { amberThreshold = max(0, redThreshold - 5) }
        }
    }

    /// Show tokens used on this Mac instead of percentages of the limit.
    @Published var showsTokens: Bool {
        didSet { defaults.set(showsTokens, forKey: Key.showsTokens) }
    }

    /// Manual limits for the local log estimate. 0 = not set.
    @Published var sessionTokenLimit: Int {
        didSet { defaults.set(sessionTokenLimit, forKey: Key.sessionTokenLimit) }
    }
    @Published var weeklyTokenLimit: Int {
        didSet { defaults.set(weeklyTokenLimit, forKey: Key.weeklyTokenLimit) }
    }

    /// Notify once per limit window when usage reaches the red threshold.
    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Key.notifications) }
    }

    /// Notify when a session that had reached red resets.
    @Published var notifySessionReset: Bool {
        didSet { defaults.set(notifySessionReset, forKey: Key.notifyReset) }
    }
    /// Notify once a week if the weekly limit is on course to run out early.
    @Published var notifyFastPace: Bool {
        didSet { defaults.set(notifyFastPace, forKey: Key.notifyPace) }
    }

    var alertOptions: AlertOptions {
        AlertOptions(atRed: notificationsEnabled, sessionReset: notifySessionReset, fastPace: notifyFastPace)
    }

    var localLimits: LocalLimits {
        LocalLimits(sessionTokens: max(0, sessionTokenLimit), weeklyTokens: max(0, weeklyTokenLimit))
    }

    var thresholds: Thresholds { Thresholds(amber: amberThreshold, red: redThreshold) }
    var refreshInterval: TimeInterval { TimeInterval(refreshMinutes * 60) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        providerMode = defaults.string(forKey: Key.providerMode).flatMap(ProviderMode.init) ?? .auto
        let minutes = defaults.object(forKey: Key.refreshMinutes) as? Int ?? 5
        refreshMinutes = min(max(minutes, Self.refreshRange.lowerBound), Self.refreshRange.upperBound)
        amberThreshold = defaults.object(forKey: Key.amber) as? Double ?? 75
        redThreshold = defaults.object(forKey: Key.red) as? Double ?? 90
        sessionTokenLimit = defaults.integer(forKey: Key.sessionTokenLimit)
        weeklyTokenLimit = defaults.integer(forKey: Key.weeklyTokenLimit)
        showsTokens = defaults.bool(forKey: Key.showsTokens)
        let atRed = defaults.bool(forKey: Key.notifications)
        notificationsEnabled = atRed
        // The newer alerts start on for anyone who already uses alerts.
        notifySessionReset = defaults.object(forKey: Key.notifyReset) as? Bool ?? atRed
        notifyFastPace = defaults.object(forKey: Key.notifyPace) as? Bool ?? atRed
    }
}
