import Foundation

protocol UsageProvider: Sendable {
    func fetch() async throws -> UsageSnapshot
}

/// Sample data for building and checking the UI.
/// Pick a scenario at launch: `open Trundle.app --args --mock-scenario amber`
struct MockProvider: UsageProvider {
    enum Scenario: String, CaseIterable, Sendable {
        case normal, amber, red, partial, stale, error, signedout

        /// Nil when `--mock-scenario` isn't passed, so real sources are used.
        static func fromLaunchArguments(_ args: [String] = ProcessInfo.processInfo.arguments) -> Scenario? {
            guard let i = args.firstIndex(of: "--mock-scenario") else { return nil }
            guard i + 1 < args.count else { return .normal }
            return Scenario(rawValue: args[i + 1]) ?? .normal
        }
    }

    struct MockError: LocalizedError {
        var errorDescription: String? { "Mock failure (simulated)" }
    }

    var scenario: Scenario = .normal

    func fetch() async throws -> UsageSnapshot {
        let now = Date()
        let session = now.addingTimeInterval(2 * 3600 + 17 * 60)
        let weekly = now.addingTimeInterval(3 * 86400 + 5 * 3600)

        func snap(_ s: Double?, _ w: Double?, fetchedAt: Date = now) -> UsageSnapshot {
            UsageSnapshot(sessionUsedPercent: s, sessionResetsAt: session,
                          weeklyUsedPercent: w, weeklyResetsAt: weekly,
                          fetchedAt: fetchedAt, source: "Mock")
        }

        switch scenario {
        case .normal: return snap(42, 18)
        case .amber: return snap(78, 40)
        case .red: return snap(93, 91)
        case .partial:
            return UsageSnapshot(sessionUsedPercent: 55, sessionResetsAt: session,
                                 weeklyUsedPercent: nil, weeklyResetsAt: nil,
                                 fetchedAt: now, source: "Mock")
        case .stale: return snap(42, 18, fetchedAt: now.addingTimeInterval(-3600))
        case .error: throw MockError()
        case .signedout:
            var s = UsageSnapshot(sessionUsedPercent: nil, sessionResetsAt: session, weeklyUsedPercent: nil, weeklyResetsAt: nil,
                                  fetchedAt: now, source: "Local logs (Claude Code: signed out)", sessionTokens: 410_000,
                                  weeklyTokens: 2_300_000, isLocalEstimate: true)
            s.fallbackReason = .claudeCodeSignedOut
            return s
        }
    }
}
