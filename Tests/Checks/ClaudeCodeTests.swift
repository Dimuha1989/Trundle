import Foundation

func registerClaudeCodeTests() {
    func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    let now = date("2026-12-23T12:45:00Z")
    let report = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 30% used · resets Dec 23 at 4:10pm (Europe/London)
    Current week (all models): 42.5% used · resets Dec 26 at 4pm (Europe/London)
    Current week (Some model): 7% used · resets Dec 26 at 4pm (Europe/London)

    What's contributing to your usage?
      92%  Start fresh when you switch tasks
    """

    test("Claude Code report gives both limits and reset times") {
        let s = try require(ClaudeCodeProvider.parse(report, now: now))
        expectEqual(s.sessionUsedPercent, 30)
        expectEqual(s.sessionResetsAt, date("2026-12-23T16:10:00Z"))
        expectEqual(s.weeklyUsedPercent, 42.5)
        expectEqual(s.weeklyResetsAt, date("2026-12-26T16:00:00Z"))
        expect(!s.isLocalEstimate)
    }
    test("Claude Code report in the newer wording") {
        let newer = "Current session: 76% used · 3h 19m of 5h · resets Dec 23 at 4:10pm (Europe/London)\nCurrent week (all models): 49% used · day 4 of 7 · resets Dec 26 at 4pm (Europe/London)"
        let s = try require(ClaudeCodeProvider.parse(newer, now: now))
        expectEqual(s.sessionUsedPercent, 76)
        expectEqual(s.sessionResetsAt, date("2026-12-23T16:10:00Z"))
        expectEqual(s.weeklyResetsAt, date("2026-12-26T16:00:00Z"))
        expectEqual(ClaudeCodeProvider.parse("Current session: 0% used · 0m of 5h", now: now)?.sessionUsedPercent, 0)
    }
    test("Claude Code report without limits gives nothing") {
        expect(ClaudeCodeProvider.parse("Estimated cost: $0.0000\nUsage: 0 input, 0 output", now: now) == nil)
        expect(ClaudeCodeProvider.parse("", now: now) == nil)
    }
    test("Claude Code report with a limit that has no reset time") {
        let s = try require(ClaudeCodeProvider.parse("Current session: 0% used\nCurrent week: 12% used · resets sometime", now: now))
        expectEqual(s.sessionUsedPercent, 0)
        expectEqual(s.weeklyUsedPercent, 12)
        expect(s.sessionResetsAt == nil && s.weeklyResetsAt == nil)
    }
    test("Claude Code reset times: zones, new year, midnight, noon, time only") {
        func reset(_ text: String, _ zone: String? = "UTC", at now: Date) -> Date? { ClaudeCodeProvider.resetDate(text, zone: zone, now: now) }
        expectEqual(reset("Dec 26 at 4pm", "America/New_York", at: now), date("2026-12-26T21:00:00Z"))
        expectEqual(reset("Jan 2 at 9:30am", at: date("2026-12-30T10:00:00Z")), date("2027-01-02T09:30:00Z"))
        let newYear = date("2026-12-30T10:31:00Z")
        expectEqual(reset("Jan 2, 2027 at 4pm", "Europe/London", at: newYear), date("2027-01-02T16:00:00Z"))
        expectEqual(reset("Jan 2 2027, 4:05pm", at: newYear), date("2027-01-02T16:05:00Z"))
        expect(reset("Feb 30, 2027 at 4pm", at: newYear) == nil)
        let report = "Current session: 35% used · resets Dec 30 at 11am (Europe/London)\nCurrent week (all models): 14% used · resets Jan 2, 2027 at 4pm (Europe/London)"
        expectEqual(ClaudeCodeProvider.parse(report, now: newYear)?.weeklyResetsAt, date("2027-01-02T16:00:00Z"))
        expectEqual(reset("Dec 24 at 12am", at: now), date("2026-12-24T00:00:00Z"))
        expectEqual(reset("Dec 24 at 12:05pm", at: now), date("2026-12-24T12:05:00Z"))
        expectEqual(reset("4:10pm", at: now), date("2026-12-23T16:10:00Z"))
        expectEqual(reset("9am", at: now), date("2026-12-24T09:00:00Z"))
        expectEqual(reset("Dec 23 at 12:40pm", at: now), date("2026-12-23T12:40:00Z"))   // just passed
    }
    test("Claude Code reset times that make no sense are dropped") {
        for text in ["soon", "Foo 3 at 4pm", "13pm", ""] {
            expect(ClaudeCodeProvider.resetDate(text, zone: "UTC", now: now) == nil, text)
        }
        expect(ClaudeCodeProvider.resetDate("4pm", zone: "Not/AZone", now: now) == nil)
    }

    // Stand-in programs, so these tests don't need Claude Code.
    func fake(_ script: String) throws -> URL {
        let url = try makeTempDirectory().appendingPathComponent("claude")
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
    test("Claude Code source runs the tool with the safe arguments") {
        let tool = try fake(#"[ "$1" = "-p" ] && [ "$2" = "/usage" ] && [ "$#" = 10 ] && [ -z "$ANTHROPIC_API_KEY" ] && echo '{"result":"Current week (all models): 5% used"}'"#)
        let s = try await ClaudeCodeProvider(locations: [URL(fileURLWithPath: "/nonexistent/claude"), tool]).fetch()
        expectEqual(s.weeklyUsedPercent, 5)
        expectEqual(s.source, "Claude Code")
    }
    test("Claude Code source explains each failure") {
        await expectThrows(.claudeCodeMissing) { _ = try await ClaudeCodeProvider(locations: []).fetch() }
        let old = try fake("echo 'unknown option' >&2; exit 1"), text = try fake("echo hello")
        let noPlan = try fake(#"if [ "$1" = auth ]; then echo '{"loggedIn":true}'; else echo '{"result":"Estimated cost: $0"}'; fi"#)
        let signedOut = try fake(#"if [ "$1" = auth ]; then echo '{"loggedIn":false}'; exit 1; else echo '{"result":"Estimated cost: $0"}'; fi"#)
        let stuck = try fake("exec sleep 20")
        await expectThrows(.claudeCodeFailed) { _ = try await ClaudeCodeProvider(locations: [old]).fetch() }
        await expectThrows(.claudeCodeFailed) { _ = try await ClaudeCodeProvider(locations: [text]).fetch() }
        await expectThrows(.claudeCodeNoLimits) { _ = try await ClaudeCodeProvider(locations: [noPlan]).fetch() }
        await expectThrows(.claudeCodeSignedOut) { _ = try await ClaudeCodeProvider(locations: [signedOut]).fetch() }
        let start = Date()
        await expectThrows(.claudeCodeFailed) { _ = try await ClaudeCodeProvider(locations: [stuck], timeout: 0.5).fetch() }
        expect(Date().timeIntervalSince(start) < 5, "a stuck tool must be stopped")
    }
}
