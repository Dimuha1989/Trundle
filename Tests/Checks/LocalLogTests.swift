import Foundation

/// Local Claude Code log estimates: line parsing, session blocks, weekly
/// totals, snapshots, and incremental reads of real files in temp folders.

private func ev(_ id: String, _ t: Date, input: Int, output: Int = 0) -> UsageEvent {
    UsageEvent(id: id, timestamp: t, tokens: TokenCounts(input: input, output: output, cacheCreation: 0, cacheRead: 0))
}

private func nearlyEqual(_ a: Double, _ b: Double, tolerance: Double = 1e-6) -> Bool {
    abs(a - b) < tolerance
}

private let utcStamp: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
    return f
}()

/// One assistant line in the shape Claude Code writes.
private func logLine(id: String, at date: Date, input: Int, output: Int = 0) -> String {
    let stamp = utcStamp.string(from: date)
    return #"{"type":"assistant","timestamp":"\#(stamp)","uuid":"00000000-0000-0000-0000-0000000000\#(id.count)","message":{"id":"\#(id)","role":"assistant","usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}"#
}

private func appendText(_ text: String, to url: URL) throws {
    if !FileManager.default.fileExists(atPath: url.path) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
}

/// A temp root with one project folder holding `session-1.jsonl`.
private func makeLogRoot() throws -> (root: URL, file: URL) {
    let root = try makeTempDirectory()
    let project = root.appendingPathComponent("project-a", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    return (root, project.appendingPathComponent("session-1.jsonl"))
}

private func anchorHour() -> Date { LocalLogProvider.floorToHour(referenceNow) }

func registerLocalLogTests() {
    // MARK: parseLine on the fixture

    test("parseLine returns the expected events for each fixture line") {
        let text = String(decoding: try fixture("local/sample.jsonl"), as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { Data($0.utf8) }
        expectEqual(lines.count, 7)
        let parsed = lines.map { LocalLogProvider.parseLine($0) }

        // Line 1 and its duplicate (line 2) share an id and identical usage.
        let expected: [(id: String, epoch: Double, total: Int)?] = [
            ("msg_synthetic_01", 1_794_405_900.123, 1350),
            ("msg_synthetic_01", 1_794_405_901.456, 1350),
            ("msg_synthetic_02", 1_794_407_400, 30),
            nil,   // user line that mentions usage
            nil,   // malformed JSON
            nil,   // assistant usage without a timestamp
            ("msg_synthetic_04", 1_794_408_300.5, 0),   // usage fields are strings: decoded as zero
        ]
        for (i, want) in expected.enumerated() {
            guard let want else {
                expectEqual(parsed[i]?.id, nil, "line \(i + 1) should be skipped")
                continue
            }
            guard let got = parsed[i] else {
                expect(false, "line \(i + 1) should parse")
                continue
            }
            expectEqual(got.id, want.id, "line \(i + 1) id")
            expect(nearlyEqual(got.timestamp.timeIntervalSince1970, want.epoch, tolerance: 0.001),
                   "line \(i + 1) timestamp was \(got.timestamp.timeIntervalSince1970)")
            expectEqual(got.tokens.total, want.total, "line \(i + 1) total")
        }

        expectEqual(parsed[0]?.tokens, TokenCounts(input: 100, output: 50, cacheCreation: 200, cacheRead: 1000))
        expectEqual(parsed[2]?.tokens, TokenCounts(input: 10, output: 20, cacheCreation: 0, cacheRead: 0))
        expectEqual(parsed[6]?.tokens, TokenCounts())

        let distinctIDs = Set(parsed.compactMap { $0?.id })
        expectEqual(distinctIDs.count, 3)
    }

    test("parseLine falls back to requestId, then uuid, when message.id is absent") {
        let withRequest = Data(#"{"type":"assistant","timestamp":"2026-11-11T14:00:00.000Z","requestId":"req_synthetic_9","uuid":"00000000-0000-0000-0000-000000000099","message":{"usage":{"input_tokens":1}}}"#.utf8)
        expectEqual(LocalLogProvider.parseLine(withRequest)?.id, "req_synthetic_9")

        let uuidOnly = Data(#"{"type":"assistant","timestamp":"2026-11-11T14:00:00.000Z","uuid":"00000000-0000-0000-0000-000000000099","message":{"usage":{"input_tokens":1}}}"#.utf8)
        expectEqual(LocalLogProvider.parseLine(uuidOnly)?.id, "00000000-0000-0000-0000-000000000099")
    }

    test("parseLine accepts a timestamp without fractional seconds") {
        let line = Data(#"{"type":"assistant","timestamp":"2026-11-11T14:00:00Z","message":{"id":"msg_synthetic_w","usage":{"input_tokens":1}}}"#.utf8)
        let event = try require(LocalLogProvider.parseLine(line))
        expect(nearlyEqual(event.timestamp.timeIntervalSince1970, 1_794_405_600))
    }

    test("parseLine ignores non-assistant lines even with usage") {
        let line = Data(#"{"type":"system","timestamp":"2026-11-11T14:00:00.000Z","message":{"id":"msg_synthetic_s","usage":{"input_tokens":1}}}"#.utf8)
        expectEqual(LocalLogProvider.parseLine(line), nil)
    }

    // MARK: currentSession

    test("currentSession floors the block start to the hour") {
        let base = anchorHour().addingTimeInterval(-4 * 3600)
        let events = [ev("e1", base.addingTimeInterval(10 * 60), input: 100)]
        let block = try require(LocalLogProvider.currentSession(events: events, now: base.addingTimeInterval(20 * 60)))
        expectEqual(block.start, base)
        expectEqual(block.end, base.addingTimeInterval(5 * 3600))
        expectEqual(block.tokens.input, 100)
    }

    test("currentSession adds events within 5 h to the same block") {
        let base = anchorHour().addingTimeInterval(-4 * 3600)
        let events = [
            ev("e1", base.addingTimeInterval(30 * 60), input: 100),
            ev("e2", base.addingTimeInterval(4 * 3600 + 59 * 60), input: 50),
        ]
        let block = try require(LocalLogProvider.currentSession(events: events,
                                                                now: base.addingTimeInterval(4 * 3600 + 59 * 60 + 30)))
        expectEqual(block.start, base)
        expectEqual(block.tokens.input, 150)
    }

    test("currentSession starts a new block at the old block's end") {
        let base = anchorHour().addingTimeInterval(-4 * 3600)
        let events = [
            ev("e1", base.addingTimeInterval(30 * 60), input: 100),
            ev("e2", base.addingTimeInterval(5 * 3600), input: 50),          // exactly at the end
            ev("e3", base.addingTimeInterval(5 * 3600 + 20 * 60), input: 7),
        ]
        let block = try require(LocalLogProvider.currentSession(events: events,
                                                                now: base.addingTimeInterval(5 * 3600 + 30 * 60)))
        expectEqual(block.start, base.addingTimeInterval(5 * 3600))
        expectEqual(block.tokens.input, 57, "the first block's 100 tokens must not carry over")
    }

    test("currentSession is nil once now is at or after the block end") {
        let base = anchorHour().addingTimeInterval(-4 * 3600)
        let events = [ev("e1", base.addingTimeInterval(30 * 60), input: 100)]
        expectEqual(LocalLogProvider.currentSession(events: events, now: base.addingTimeInterval(5 * 3600)) == nil, true)
        expectEqual(LocalLogProvider.currentSession(events: events, now: base.addingTimeInterval(6 * 3600)) == nil, true)
        expectEqual(LocalLogProvider.currentSession(events: [], now: base) == nil, true)
    }

    test("currentSession ignores events after now") {
        let base = anchorHour().addingTimeInterval(-4 * 3600)
        let events = [
            ev("e1", base.addingTimeInterval(30 * 60), input: 100),
            ev("e2", base.addingTimeInterval(2 * 3600), input: 50),
        ]
        let block = try require(LocalLogProvider.currentSession(events: events, now: base.addingTimeInterval(3600)))
        expectEqual(block.tokens.input, 100)

        let onlyFuture = [ev("e3", base.addingTimeInterval(2 * 3600), input: 50)]
        expectEqual(LocalLogProvider.currentSession(events: onlyFuture, now: base.addingTimeInterval(3600)) == nil, true)
    }

    // MARK: weeklyTokens

    test("weeklyTokens includes events in the last 7 days and excludes older and future ones") {
        let now = referenceNow
        let events = [
            ev("old-8d", now.addingTimeInterval(-8 * 86_400), input: 5000),
            ev("edge-7d", now.addingTimeInterval(-7 * 86_400), input: 1000),        // exactly 7 days: excluded
            ev("in-1", now.addingTimeInterval(-7 * 86_400 + 3600), input: 20),
            ev("in-2", now.addingTimeInterval(-86_400), input: 10),
            ev("now", now, input: 40),
            ev("future", now.addingTimeInterval(3600), input: 3000),
        ]
        expectEqual(LocalLogProvider.weeklyTokens(events: events, now: now).input, 70)
    }

    // MARK: snapshot

    test("snapshot without limits has no percentages but has token counts") {
        let now = referenceNow
        let events = [ev("e1", now.addingTimeInterval(-3600), input: 100)]
        let snap = LocalLogProvider.snapshot(events: events, now: now, limits: LocalLimits())
        expectEqual(snap.sessionUsedPercent, nil)
        expectEqual(snap.weeklyUsedPercent, nil)
        expectEqual(snap.sessionTokens, 100)
        expectEqual(snap.weeklyTokens, 100)
        expectEqual(snap.weeklyResetsAt, nil)
        expectEqual(snap.sessionResetsAt, LocalLogProvider.floorToHour(now.addingTimeInterval(-3600)).addingTimeInterval(5 * 3600))
        expect(snap.isLocalEstimate)
        expectEqual(snap.source, "Local logs")
        expectEqual(snap.fetchedAt, now)
    }

    test("snapshot with limits gives correct percentages") {
        let now = referenceNow
        let events = [ev("e1", now.addingTimeInterval(-3600), input: 100)]
        let snap = LocalLogProvider.snapshot(events: events, now: now,
                                             limits: LocalLimits(sessionTokens: 1000, weeklyTokens: 400))
        let sessionPercent = try require(snap.sessionUsedPercent)
        let weeklyPercent = try require(snap.weeklyUsedPercent)
        expect(nearlyEqual(sessionPercent, 10))
        expect(nearlyEqual(weeklyPercent, 25))
        expectEqual(snap.weeklyResetsAt, nil)
    }

    // MARK: floorToHour

    test("floorToHour rounds down to the start of the hour") {
        let top = 1_794_412_800.0   // 2026-11-11T16:00:00Z
        expectEqual(LocalLogProvider.floorToHour(Date(timeIntervalSince1970: top + 37 * 60 + 12.345)),
                    Date(timeIntervalSince1970: top))
        expectEqual(LocalLogProvider.floorToHour(Date(timeIntervalSince1970: top)),
                    Date(timeIntervalSince1970: top))
        expectEqual(LocalLogProvider.floorToHour(Date(timeIntervalSince1970: top - 0.001)),
                    Date(timeIntervalSince1970: top - 3600))
    }

    // MARK: files on disk

    test("fetch totals local files, counting each id once") {
        let (root, file) = try makeLogRoot()
        let now = Date()
        try appendText(logLine(id: "it_a1", at: now.addingTimeInterval(-300), input: 100) + "\n"
                       + logLine(id: "it_a2", at: now.addingTimeInterval(-200), input: 200) + "\n", to: file)
        let provider = LocalLogProvider(root: root)
        let snap = try await provider.fetch()
        expectEqual(snap.sessionTokens, 300)
        expectEqual(snap.weeklyTokens, 300)
        expect(snap.isLocalEstimate)
    }

    test("fetch reads only appended lines and does not double count duplicates") {
        let (root, file) = try makeLogRoot()
        let now = Date()
        let a1 = logLine(id: "it_a1", at: now.addingTimeInterval(-300), input: 100)
        try appendText(a1 + "\n" + logLine(id: "it_a2", at: now.addingTimeInterval(-200), input: 200) + "\n", to: file)
        let provider = LocalLogProvider(root: root)
        let weekly1 = try await provider.fetch().weeklyTokens
        expectEqual(weekly1, 300)

        let a3 = logLine(id: "it_a3", at: now.addingTimeInterval(-100), input: 50)
        try appendText(a3 + "\n", to: file)
        let weekly2 = try await provider.fetch().weeklyTokens
        expectEqual(weekly2, 350)

        try appendText(a3 + "\n" + a1 + "\n", to: file)   // duplicates of earlier ids
        let weekly3 = try await provider.fetch().weeklyTokens
        expectEqual(weekly3, 350)
    }

    test("fetch waits for a partly written last line to be completed") {
        let (root, file) = try makeLogRoot()
        let now = Date()
        try appendText(logLine(id: "it_a1", at: now.addingTimeInterval(-300), input: 100) + "\n", to: file)
        let provider = LocalLogProvider(root: root)
        let weekly4 = try await provider.fetch().weeklyTokens
        expectEqual(weekly4, 100)

        let a4 = logLine(id: "it_a4", at: now.addingTimeInterval(-60), input: 1000)
        let cut = a4.index(a4.startIndex, offsetBy: a4.count / 2)
        try appendText(String(a4[..<cut]), to: file)               // no trailing newline yet
        let weekly5 = try await provider.fetch().weeklyTokens
        expectEqual(weekly5, 100, "a partial line must not count")

        try appendText(String(a4[cut...]) + "\n", to: file)
        let weekly6 = try await provider.fetch().weeklyTokens
        expectEqual(weekly6, 1100)
    }

    test("fetch does not double count when a file is replaced by a shorter copy with the same ids") {
        let (root, file) = try makeLogRoot()
        let now = Date()
        let a1 = logLine(id: "it_a1", at: now.addingTimeInterval(-300), input: 100)
        let a2 = logLine(id: "it_a2", at: now.addingTimeInterval(-200), input: 200)
        try appendText(a1 + "\n" + a2 + "\n", to: file)
        let provider = LocalLogProvider(root: root)
        let weekly7 = try await provider.fetch().weeklyTokens
        expectEqual(weekly7, 300)

        // Same inode, shorter content: the reader must start again from the top.
        try (a2 + "\n").write(to: file, atomically: false, encoding: .utf8)
        let weekly8 = try await provider.fetch().weeklyTokens
        expectEqual(weekly8, 300)

        // New inode (atomic replace) with the same ids.
        try (a1 + "\n" + a2 + "\n").write(to: file, atomically: true, encoding: .utf8)
        let weekly9 = try await provider.fetch().weeklyTokens
        expectEqual(weekly9, 300)
    }

    test("fetch finds .jsonl files in nested folders and ignores other files") {
        let (root, _) = try makeLogRoot()
        let now = Date()
        let nested = root.appendingPathComponent("project-b/nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try appendText(logLine(id: "it_b1", at: now.addingTimeInterval(-100), input: 10) + "\n",
                       to: nested.appendingPathComponent("deep.jsonl"))
        try appendText(logLine(id: "it_b2", at: now.addingTimeInterval(-100), input: 999) + "\n",
                       to: nested.appendingPathComponent("notes.txt"))

        let provider = LocalLogProvider(root: root)
        let weekly10 = try await provider.fetch().weeklyTokens
        expectEqual(weekly10, 10)
    }

    test("fetch throws noLogs when the root folder is missing") {
        let missing = try makeTempDirectory().appendingPathComponent("does-not-exist", isDirectory: true)
        let provider = LocalLogProvider(root: missing)
        do {
            _ = try await provider.fetch()
            expect(false, "expected noLogs, nothing was thrown")
        } catch let error as UsageError {
            if case .noLogs = error {} else { expect(false, "expected noLogs, got \(error)") }
        } catch {
            expect(false, "expected a UsageError, got \(error)")
        }
    }
}
