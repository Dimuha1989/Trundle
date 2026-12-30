import Foundation

private struct Stub: UsageProvider {
    let result: Result<UsageSnapshot, UsageError>
    func fetch() async throws -> UsageSnapshot { try result.get() }
}

func registerFallbackTests() {
    func snapshot(_ source: String) -> UsageSnapshot {
        UsageSnapshot(sessionUsedPercent: 10, sessionResetsAt: nil, weeklyUsedPercent: 20, weeklyResetsAt: nil,
                      fetchedAt: referenceNow, source: source)
    }
    let logs = Stub(result: .success(snapshot("Local logs")))

    test("fallback isn't used when the primary works") {
        let provider = FallbackProvider(primaryName: "Claude Code", primary: Stub(result: .success(snapshot("Claude Code"))), fallback: logs)
        let result = try await provider.fetch()
        expectEqual(result, snapshot("Claude Code"))
    }
    test("fallback says why the primary wasn't used") {
        for (error, reason) in [(UsageError.claudeCodeMissing, "not installed"), (.claudeCodeNoLimits, "no plan limits"), (.claudeCodeSignedOut, "signed out"), (.claudeCodeFailed, "no answer")] {
            let result = try await FallbackProvider(primaryName: "Claude Code", primary: Stub(result: .failure(error)), fallback: logs).fetch()
            expectEqual(result.source, "Local logs (Claude Code: \(reason))")
            expectEqual(result.fallbackReason, error)
        }
    }
    test("fallback reports its own error when both fail") {
        let provider = FallbackProvider(primaryName: "Claude Code", primary: Stub(result: .failure(.claudeCodeMissing)),
                                        fallback: Stub(result: .failure(.noLogs(path: "x"))))
        await expectThrows(.noLogs(path: "x")) { _ = try await provider.fetch() }
    }
}
