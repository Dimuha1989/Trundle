import Foundation

/// Proves the harness itself runs (sync, async and throwing tests).
func registerHarnessTests() {
    test("harness runs a synchronous test") {
        expectEqual(1 + 1, 2)
    }
    test("harness runs an async test") {
        let value = await Task { 42 }.value
        expectEqual(value, 42)
    }
    test("harness checks thrown UsageError") {
        await expectThrows(.claudeCodeMissing) { throw UsageError.claudeCodeMissing }
    }
}
