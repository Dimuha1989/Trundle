import Foundation
import SQLite3

/// Reads usage totals from OpenCode's own database, read-only. It asks only
/// for the provider, model, time and token counts of each reply, never the
/// text of a conversation or anything from the other tables.
///
/// The database layout isn't documented. If it changes, this returns nil and
/// the By tool view leaves OpenCode out.
struct OpenCodeReader: Sendable {
    static var defaultFile: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".local/share/opencode/opencode.db")
    }

    var file = Self.defaultFile

    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func buckets(since: Date) -> [ToolBucket]? {
        guard exists else { return nil }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(database, 1000)

        let query = """
        SELECT json_extract(data, '$.model.providerID'), json_extract(data, '$.model.id'),
               time_created / 3600000, COUNT(*),
               SUM(COALESCE(json_extract(data, '$.tokens.input'), 0) + COALESCE(json_extract(data, '$.tokens.output'), 0)
                 + COALESCE(json_extract(data, '$.tokens.reasoning'), 0) + COALESCE(json_extract(data, '$.tokens.cache.write'), 0))
        FROM session_message
        WHERE type = 'assistant' AND time_created >= ? AND json_extract(data, '$.tokens') IS NOT NULL
        GROUP BY 1, 2, 3
        """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))

        var buckets: [ToolBucket] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let provider = sqlite3_column_text(statement, 0), let model = sqlite3_column_text(statement, 1) else { continue }
                buckets.append(ToolBucket(
                    hour: Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 2)) * 3600),
                    tool: ToolRules.tool(provider: String(cString: provider), model: String(cString: model)),
                    replies: Int(sqlite3_column_int64(statement, 3)),
                    newTokens: Int(sqlite3_column_int64(statement, 4))))
            case SQLITE_DONE:
                return buckets
            default:
                return nil
            }
        }
    }
}
