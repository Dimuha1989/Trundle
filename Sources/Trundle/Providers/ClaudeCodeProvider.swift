import AppKit

/// Asks Claude Code for its own usage report: `claude -p "/usage"`.
///
/// `/usage` is a local command: it sends no message to Claude and costs
/// nothing (checked 23 Dec 2026: 0 turns, $0, about a second). Claude Code
/// uses its own sign-in, so this app never sees a credential.
///
/// The report is text meant for people, so its wording can change between
/// versions. Anything that can't be read becomes "unavailable".
struct ClaudeCodeProvider: UsageProvider {
    /// Menu bar apps don't inherit the shell's PATH, so look in the places
    /// Claude Code's installers use.
    static var defaultLocations: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appendingPathComponent(".local/bin/claude"),
                URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
                URL(fileURLWithPath: "/usr/local/bin/claude"),
                home.appendingPathComponent(".claude/local/claude"),
                home.appendingPathComponent(".npm-global/bin/claude"),
                home.appendingPathComponent(".bun/bin/claude")]
    }

    /// Runs only the report: nothing saved, and none of the user's hooks,
    /// plugins, tools or MCP servers started.
    static let arguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence",
                            "--strict-mcp-config", "--setting-sources", "", "--tools", ""]

    var locations = Self.defaultLocations
    var timeout: TimeInterval = 30

    var tool: URL? { locations.first { FileManager.default.isExecutableFile(atPath: $0.path) } }

    func fetch() async throws -> UsageSnapshot {
        guard let tool else { throw UsageError.claudeCodeMissing }
        let (output, status) = try await run(tool, Self.arguments)
        guard status == 0 else { throw UsageError.claudeCodeFailed }
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let report = object["result"] as? String else { throw UsageError.claudeCodeFailed }
        if let snapshot = Self.parse(report, now: Date()) { return snapshot }
        // No limits listed: signed out, or a plan that has none?
        let (answer, _) = try await run(tool, ["auth", "status"])
        let details = try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
        throw details?["loggedIn"] as? Bool == false ? UsageError.claudeCodeSignedOut : UsageError.claudeCodeNoLimits
    }

    /// Opens Terminal with Claude Code's own sign-in, which continues in the
    /// browser. Trundle never sees the account or password.
    @MainActor func openSignIn() {
        guard let tool else { return }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("Sign in to Claude Code.command")
        let path = tool.path.replacingOccurrences(of: "'", with: "'\\''")
        let text = "#!/bin/sh\nclear\n'\(path)' auth login\necho\necho 'You can close this window.'\n"
        do {
            try Data(text.utf8).write(to: script, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
        } catch {
            NSSound.beep()
        }
    }

    private func run(_ tool: URL, _ arguments: [String]) async throws -> (output: Data, status: Int32) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        // Not the user's current project, and not a privacy-protected folder.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let own = ProcessInfo.processInfo.environment
        var environment = ["PATH": (locations.map { $0.deletingLastPathComponent().path }
                                    + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"] { environment[key] = own[key] }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do { try process.run() } catch {
                    continuation.resume(throwing: UsageError.claudeCodeFailed)
                    return
                }
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                if process.terminationReason == .exit {
                    continuation.resume(returning: (data, process.terminationStatus))
                } else {
                    continuation.resume(throwing: UsageError.claudeCodeFailed)
                }
            }
        }
    }

    // MARK: - Reading the report (pure, unit tested)

    /// Reads lines such as
    /// `Current session: 30% used · resets Dec 23 at 4:10pm (Europe/London)`.
    /// Nil when neither limit is listed, e.g. when signed out.
    static func parse(_ report: String, now: Date) -> UsageSnapshot? {
        let session = limit("Current session", in: report, now: now)
        let week = limit("Current week (all models)", in: report, now: now) ?? limit("Current week", in: report, now: now)
        guard session != nil || week != nil else { return nil }
        return UsageSnapshot(sessionUsedPercent: session?.percent, sessionResetsAt: session?.resetsAt,
                             weeklyUsedPercent: week?.percent, weeklyResetsAt: week?.resetsAt,
                             fetchedAt: now, source: "Claude Code")
    }

    private static func limit(_ name: String, in report: String, now: Date) -> (percent: Double, resetsAt: Date?)? {
        let pattern = "(?m)^\\s*" + NSRegularExpression.escapedPattern(for: name)
            + ":\\s*([0-9]+(?:\\.[0-9]+)?)% used(?:.*?resets\\s+([^\\n(]+?)\\s*(?:\\(([^)\\n]+)\\))?\\s*$|[^\\n]*$)"
        guard let found = groups(pattern, in: report), let number = found[1], let percent = Double(number) else { return nil }
        return (percent, found[2].flatMap { resetDate($0, zone: found[3], now: now) })
    }

    /// `Dec 23 at 4:10pm`, `Jan 2, 2027 at 4pm` or `4:10pm`. The report gives
    /// the year only when it isn't this one, and sometimes leaves out the day,
    /// so otherwise take the next such moment.
    static func resetDate(_ text: String, zone: String?, now: Date) -> Date? {
        let pattern = "^(?:([A-Za-z]{3})[a-z]*\\.? ([0-9]{1,2})(?:,? ([0-9]{4}))?,? (?:at )?)?([0-9]{1,2})(?::([0-9]{2}))? ?([AaPp][Mm])?$"
        guard let found = groups(pattern, in: text), var hour = found[4].flatMap({ Int($0) }) else { return nil }
        if let half = found[6]?.lowercased() {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        var calendar = Calendar(identifier: .gregorian)
        if let zone {
            guard let timeZone = TimeZone(identifier: zone) else { return nil }
            calendar.timeZone = timeZone
        }
        var parts = DateComponents(hour: hour, minute: found[5].flatMap { Int($0) } ?? 0)
        if let month = found[1]?.lowercased() {
            let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            guard let index = months.firstIndex(of: month) else { return nil }
            parts.month = index + 1
            parts.day = found[2].flatMap { Int($0) }
            if let year = found[3].flatMap({ Int($0) }) {
                parts.year = year
                return parts.isValidDate(in: calendar) ? calendar.date(from: parts) : nil
            }
        }
        // Allow a reset from the last few minutes, not just future ones.
        return calendar.nextDate(after: now.addingTimeInterval(-600), matching: parts, matchingPolicy: .nextTime)
    }

    private static func groups(_ pattern: String, in text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
}
