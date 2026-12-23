import Foundation
import SQLite3

func registerToolUsageTests() {
    let hour = 3600.0, day = 86_400.0
    let start = referenceNow.addingTimeInterval(-3 * day)
    let end = start.addingTimeInterval(HistoryWeek.length)
    let deepSeek = Tool(name: "DeepSeek in OpenCode", limit: .separate)
    func bucket(_ offset: Double, _ tool: Tool, _ tokens: Int, replies: Int = 1) -> ToolBucket {
        ToolBucket(hour: start.addingTimeInterval(offset), tool: tool, replies: replies, newTokens: tokens)
    }

    test("tools: models are named and marked by who pays") {
        expectEqual(ToolRules.tool(provider: "claude-agent", model: "opus"), .claudeInOpenCode)
        expectEqual(ToolRules.tool(provider: "opencode-go", model: "deepseek-v4.1-flash"), deepSeek)
        expectEqual(ToolRules.tool(provider: "opencode", model: "deepseek-v4.1-flash-free"), deepSeek)
        expectEqual(ToolRules.tool(provider: "anthropic", model: "claude-opus").limit, .unknown)
        expectEqual(ToolRules.tool(provider: "x", model: "brand-new-1").name, "brand-new-1 in OpenCode")
    }
    test("tools: totals keep to the week, Claude first") {
        let rows = ToolRules.totals([bucket(-hour, .claudeCode, 999), bucket(0, deepSeek, 50, replies: 3), bucket(hour, .claudeInOpenCode, 5),
                                     bucket(day, .claudeCode, 10), bucket(2 * day, deepSeek, 7), bucket(HistoryWeek.length, deepSeek, 999)],
                                    from: start, to: end)
        expectEqual(rows.map(\.tool), [.claudeCode, .claudeInOpenCode, deepSeek])
        expectEqual(rows.map(\.newTokens), [10, 5, 57])
        expectEqual(rows.last?.replies, 4)
    }
    test("tools: extra models fold into one row and nothing is lost") {
        let many = (1...4).map { bucket(0, Tool(name: "M\($0)", limit: .separate), $0 * 10) }
        let all = many + [bucket(0, .claudeCode, 1), bucket(0, .claudeInOpenCode, 2)]
        let rows = ToolRules.totals(all, from: start, to: end)
        expectEqual(rows.map(\.tool.name), ["Claude Code", "Claude in OpenCode", "M4", "Other models"])
        expectEqual(rows.map(\.newTokens), [1, 2, 40, 60])
        let days = ToolRules.days(all, rows: rows, from: start, to: end)
        expectEqual(days.map(\.newTokens).reduce(0, +), 103)
    }
    test("tools: days add up to the week") {
        let all = (0..<168).map { bucket(Double($0) * hour, $0 % 3 == 0 ? deepSeek : .claudeCode, $0) }
        let rows = ToolRules.totals(all, from: start, to: end)
        let days = ToolRules.days(all, rows: rows, from: start, to: end)
        expectEqual(days.map(\.newTokens).reduce(0, +), (0..<168).reduce(0, +))
        expectEqual(days.first?.start, start)
        expectEqual(days.last?.end, end)
    }
    test("tools: chart scale and note") {
        expectEqual(ToolRules.slots([ToolTotal(tool: .claudeCode), ToolTotal(tool: deepSeek), ToolTotal(tool: .other)]), [0, 2, 3])
        expectEqual([0, 1, 1200, 2000, 670_000, 5_100_000].map(ToolRules.roundTop), [1000, 1, 2000, 2000, 1_000_000, 10_000_000])
        expectEqual(ToolRules.note([ToolTotal(tool: .claudeCode), ToolTotal(tool: deepSeek)]), "DeepSeek doesn't use your Claude limit.")
        expect(ToolRules.note([ToolTotal(tool: .claudeCode)]) == nil)
    }

    test("OpenCode reader totals replies by hour and ignores the rest") {
        let file = try makeTempDirectory().appendingPathComponent("opencode.db")
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        let ms = Int64(HistoryRules.nearestHour(referenceNow).timeIntervalSince1970 * 1000)
        func row(_ type: String, _ time: Int64, _ json: String) {
            let sql = "INSERT INTO session_message (type, time_created, data) VALUES ('\(type)', \(time), '\(json)')"
            expectEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        sqlite3_exec(db, "CREATE TABLE session_message (id TEXT, type TEXT, time_created INTEGER, data TEXT)", nil, nil, nil)
        let model = #""model":{"providerID":"opencode-go","id":"deepseek-v4.1-flash"}"#
        row("assistant", ms, "{\(model),\"tokens\":{\"input\":100,\"output\":20,\"reasoning\":3,\"cache\":{\"read\":9999,\"write\":4}}}")
        row("assistant", ms + 60_000, "{\(model),\"tokens\":{\"input\":10}}")
        row("assistant", ms, "{\(model)}")                                   // failed reply, no tokens
        row("user", ms, "{\(model),\"tokens\":{\"input\":5000}}")
        row("assistant", ms - 86_400_000, "{\(model),\"tokens\":{\"input\":5000}}")
        sqlite3_close(db)
        let found = OpenCodeReader(file: file).buckets(since: referenceNow.addingTimeInterval(-hour))
        expectEqual(found, [ToolBucket(hour: HistoryRules.nearestHour(referenceNow), tool: deepSeek, replies: 2, newTokens: 137)])
    }
    test("OpenCode reader copes with a missing or changed database") {
        let folder = try makeTempDirectory()
        expect(OpenCodeReader(file: folder.appendingPathComponent("none.db")).buckets(since: referenceNow) == nil)
        let odd = folder.appendingPathComponent("odd.db")
        try Data("not a database".utf8).write(to: odd)
        expect(OpenCodeReader(file: odd).buckets(since: referenceNow) == nil)
    }
    test("Claude Code logs leave out what OpenCode started") {
        let folder = try makeTempDirectory()
        let time = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7200))
        func line(_ id: String, _ entry: String, _ input: Int) -> String {
            #"{"type":"assistant","entrypoint":"\#(entry)","timestamp":"\#(time)","message":{"id":"\#(id)","usage":{"input_tokens":\#(input),"output_tokens":1,"cache_creation_input_tokens":2,"cache_read_input_tokens":500}}}"# + "\n"
        }
        let text = line("a", "claude-desktop", 10) + line("a", "claude-desktop", 10) + line("b", "cli", 20) + line("c", "opencode", 4000)
        try Data(text.utf8).write(to: folder.appendingPathComponent("x.jsonl"))
        let found = try await LocalLogProvider(root: folder, retention: ToolUsageStore.reach).claudeCodeBuckets()
        expectEqual(found.map(\.newTokens).reduce(0, +), 36)
        expectEqual(found.map(\.replies).reduce(0, +), 2)
        expect(found.allSatisfy { $0.tool == .claudeCode })
    }
}
