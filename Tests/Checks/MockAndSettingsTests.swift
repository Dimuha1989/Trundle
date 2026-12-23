import Foundation

/// Mock scenarios for the UI, and AppSettings defaults, clamping and persistence.
/// Settings use a throwaway UserDefaults suite, never UserDefaults.standard.

private func throwawayDefaults() -> (defaults: UserDefaults, name: String) {
    let name = "TrundleChecks-\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)
}

func registerMockAndSettingsTests() {
    // MARK: MockProvider

    test("Scenario.fromLaunchArguments is nil without the flag") {
        expectEqual(MockProvider.Scenario.fromLaunchArguments(["Trundle"]), nil)
    }

    test("Scenario.fromLaunchArguments reads each known name") {
        for scenario in MockProvider.Scenario.allCases {
            expectEqual(MockProvider.Scenario.fromLaunchArguments(["app", "--mock-scenario", scenario.rawValue]),
                        scenario)
        }
    }

    test("Scenario.fromLaunchArguments falls back to normal for an unknown name") {
        expectEqual(MockProvider.Scenario.fromLaunchArguments(["app", "--mock-scenario", "bogus"]), .normal)
    }

    test("Scenario.fromLaunchArguments falls back to normal when the flag is last") {
        expectEqual(MockProvider.Scenario.fromLaunchArguments(["app", "--mock-scenario"]), .normal)
    }

    test("MockProvider(.error) throws") {
        await expectThrows {
            _ = try await MockProvider(scenario: .error).fetch()
        }
    }

    test("MockProvider(.partial) has no weekly figures") {
        let snap = try await MockProvider(scenario: .partial).fetch()
        expectEqual(snap.sessionUsedPercent, 55)
        expectEqual(snap.weeklyUsedPercent, nil)
        expectEqual(snap.weeklyResetsAt, nil)
    }

    test("MockProvider(.stale) is older than the refresh window") {
        let snap = try await MockProvider(scenario: .stale).fetch()
        expect(Date().timeIntervalSince(snap.fetchedAt) > 3600 - 5, "fetchedAt should be about an hour old")
    }

    // MARK: AppSettings

    test("AppSettings defaults are auto, 5 minutes, 75/90, no limits, notifications off") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let s = AppSettings(defaults: defaults)
            expectEqual(s.providerMode, .auto)
            expectEqual(s.refreshMinutes, 5)
            expectEqual(s.refreshInterval, 300)
            expectEqual(s.thresholds, Thresholds(amber: 75, red: 90))
            expectEqual(s.sessionTokenLimit, 0)
            expectEqual(s.weeklyTokenLimit, 0)
            expect(!s.notificationsEnabled)
        }
    }

    test("raising amber to red or above pushes red to amber + 5, capped at 100") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let s = AppSettings(defaults: defaults)
            s.amberThreshold = 85                       // below red: red unchanged
            expectEqual(s.redThreshold, 90)
            s.amberThreshold = 92
            expectEqual(s.redThreshold, 97)
            expectEqual(s.amberThreshold, 92)
            s.amberThreshold = 99
            expectEqual(s.redThreshold, 100, "red is capped at 100")
        }
    }

    test("lowering red to amber or below pulls amber to red - 5, floored at 0") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let s = AppSettings(defaults: defaults)
            s.redThreshold = 70
            expectEqual(s.amberThreshold, 65)
            expectEqual(s.redThreshold, 70)
            s.redThreshold = 3
            expectEqual(s.amberThreshold, 0, "amber is floored at 0")
        }
    }

    test("a stored refresh interval outside 1-30 minutes is clamped on load") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(0, forKey: "refreshMinutes")
            expectEqual(AppSettings(defaults: defaults).refreshMinutes, 1)
            defaults.set(99, forKey: "refreshMinutes")
            expectEqual(AppSettings(defaults: defaults).refreshMinutes, 30)
            defaults.set(12, forKey: "refreshMinutes")
            expectEqual(AppSettings(defaults: defaults).refreshMinutes, 12)
        }
    }

    test("settings persist to a new AppSettings on the same suite") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let first = AppSettings(defaults: defaults)
            first.providerMode = .local
            first.refreshMinutes = 10
            first.amberThreshold = 60
            first.redThreshold = 80
            first.sessionTokenLimit = 1000
            first.weeklyTokenLimit = 5000
            first.notificationsEnabled = true

            let second = AppSettings(defaults: defaults)
            expectEqual(second.providerMode, .local)
            expectEqual(second.refreshMinutes, 10)
            expectEqual(second.thresholds, Thresholds(amber: 60, red: 80))
            expectEqual(second.localLimits, LocalLimits(sessionTokens: 1000, weeklyTokens: 5000))
            expect(second.notificationsEnabled)
        }
    }

    test("negative token limits are treated as not set") {
        await MainActor.run {
            let (defaults, name) = throwawayDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let s = AppSettings(defaults: defaults)
            s.sessionTokenLimit = -5
            s.weeklyTokenLimit = -1
            expectEqual(s.localLimits, LocalLimits(sessionTokens: 0, weeklyTokens: 0))
        }
    }
}
