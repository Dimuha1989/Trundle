import Foundation

/// One reading of usage from any provider.
///
/// Percentages are optional: a figure the report no longer carries, or a
/// local-log reading with no manual limit set, degrades to "unavailable" instead of a fake 0%.
struct UsageSnapshot: Equatable, Sendable {
    var sessionUsedPercent: Double?   // 0 to 100
    var sessionResetsAt: Date?
    var weeklyUsedPercent: Double?
    var weeklyResetsAt: Date?
    var fetchedAt: Date
    var source: String

    /// Raw token counts. Only the local log provider fills these.
    var sessionTokens: Int? = nil
    var weeklyTokens: Int? = nil
    /// True for estimates from local Claude Code logs: they cover Claude Code only
    /// and cannot know the real limit.
    var isLocalEstimate = false
    /// Why this is an estimate rather than the real figure, in Auto.
    var fallbackReason: UsageError? = nil
}

/// What the UI should show, derived from the latest snapshot and error.
enum DisplayState: Equatable {
    case loading
    case current(UsageSnapshot)
    case stale(UsageSnapshot)
    case unavailable(reason: String, lastGood: UsageSnapshot?)

    /// Pure so it can be unit tested.
    static func make(snapshot: UsageSnapshot?, error: String?, now: Date, refreshInterval: TimeInterval) -> DisplayState {
        if let error { return .unavailable(reason: error, lastGood: snapshot) }
        guard let snapshot else { return .loading }
        if now.timeIntervalSince(snapshot.fetchedAt) > 2 * refreshInterval { return .stale(snapshot) }
        return .current(snapshot)
    }

    var snapshot: UsageSnapshot? {
        switch self {
        case .loading: return nil
        case .current(let s), .stale(let s): return s
        case .unavailable(_, let s): return s
        }
    }

    /// True when the numbers on screen must not be read as live.
    var isMuted: Bool {
        if case .current = self { return false }
        return true
    }
}

enum UsageError: LocalizedError, Equatable {
    case noLogs(path: String)
    case unreadable(path: String, reason: String)
    // Claude Code source
    case claudeCodeMissing
    case claudeCodeSignedOut
    case claudeCodeNoLimits
    case claudeCodeFailed

    var errorDescription: String? {
        switch self {
        case .noLogs(let path): return "No Claude Code logs found in \(path)"
        case .unreadable(let path, let reason): return "Can't read \(path): \(reason)"
        case .claudeCodeMissing: return "Claude Code isn't installed. Install it and sign in, or choose another source in Settings."
        case .claudeCodeSignedOut: return "Claude Code is signed out, so your percentages aren't available."
        case .claudeCodeNoLimits: return "Claude Code didn't report any plan limits. Check it's signed in to a Pro or Max plan."
        case .claudeCodeFailed: return "Claude Code couldn't report usage. Updating it may help."
        }
    }

    /// Short reason used when Auto falls back to local logs.
    var shortReason: String {
        switch self {
        case .claudeCodeMissing: return "not installed"
        case .claudeCodeSignedOut: return "signed out"
        case .claudeCodeNoLimits: return "no plan limits"
        case .claudeCodeFailed: return "no answer"
        default: return "unavailable"
        }
    }
}
