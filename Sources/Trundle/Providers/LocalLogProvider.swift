import Foundation

struct TokenCounts: Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheCreation = 0
    var cacheRead = 0

    var total: Int { input + output + cacheCreation + cacheRead }
    /// Leaves out text that was already cached and only re-read.
    var new: Int { input + output + cacheCreation }

    static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output,
                    cacheCreation: a.cacheCreation + b.cacheCreation, cacheRead: a.cacheRead + b.cacheRead)
    }
}

/// One de-duplicated API response recorded in a Claude Code log.
struct UsageEvent: Equatable, Sendable {
    let id: String
    let timestamp: Date
    let tokens: TokenCounts
    /// Started by OpenCode, which runs Claude Code behind the scenes.
    var viaOpenCode = false
    /// What it would cost on the API, for weighing models against each other.
    var cost = 0.0
}

struct LocalLimits: Equatable, Sendable {
    /// 0 means "not set": the UI then shows raw tokens, never a percentage.
    var sessionTokens = 0
    var weeklyTokens = 0
}

/// Estimates usage from Claude Code's own logs under ~/.claude/projects.
///
/// Verified on this machine (Nov 2026): only `"type":"assistant"` lines carry
/// `message.usage`; the same response is logged several times with identical
/// usage, so events are de-duplicated on `message.id` (then `requestId`).
/// Inferred, not documented: the 5-hour session starts at the first message
/// (floored to the hour) and the next message after it ends starts a new one.
actor LocalLogProvider: UsageProvider {
    static let sessionLength: TimeInterval = 5 * 3600
    static let weekLength: TimeInterval = 7 * 86_400
    /// How far back to keep events; a little over a week so the session chain
    /// leading into the current week is known.
    static let retention: TimeInterval = weekLength + sessionLength + 3600

    private struct FileState {
        var inode: UInt64
        var offset: UInt64
    }

    private let root: URL
    private let retention: TimeInterval
    private var limits: LocalLimits
    private var files: [String: FileState] = [:]
    private var events: [String: UsageEvent] = [:]

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects"),
         limits: LocalLimits = LocalLimits(), retention: TimeInterval = LocalLogProvider.retention) {
        self.root = root
        self.retention = retention
        self.limits = limits
    }

    func update(limits: LocalLimits) { self.limits = limits }

    func fetch() async throws -> UsageSnapshot {
        let now = Date()
        try scan(now: now)
        let sorted = events.values.sorted { $0.timestamp < $1.timestamp }
        return Self.snapshot(events: sorted, now: now, limits: limits)
    }

    /// Claude Code's own usage per hour, leaving out what OpenCode started
    /// (OpenCode's records cover that).
    func claudeCodeBuckets() throws -> [ToolBucket] {
        try scan(now: Date())
        var byHour: [Date: ToolBucket] = [:]
        for event in events.values where !event.viaOpenCode {
            let hour = Self.floorToHour(event.timestamp)
            byHour[hour, default: ToolBucket(hour: hour, tool: .claudeCode, replies: 0, newTokens: 0)].replies += 1
            byHour[hour]?.newTokens += event.tokens.new
        }
        return byHour.values.sorted { $0.hour < $1.hour }
    }

    /// Everything Claude did on this Mac: tokens per hour for Claude Code
    /// itself (OpenCode's records cover its own), and the cost of each reply.
    func claudeWork() throws -> (buckets: [ToolBucket], work: [ClaudeWork]) {
        let buckets = try claudeCodeBuckets()
        let work = events.values.map {
            ClaudeWork(time: $0.timestamp, cost: $0.cost, newTokens: $0.tokens.new, tool: $0.viaOpenCode ? .claudeInOpenCode : .claudeCode)
        }
        return (buckets, work.sorted { $0.time < $1.time })
    }

    // MARK: - Reading

    private func scan(now: Date) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw UsageError.noLogs(path: Self.displayPath(root))
        }
        guard fm.isReadableFile(atPath: root.path) else {
            throw UsageError.unreadable(path: Self.displayPath(root), reason: "permission denied")
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            throw UsageError.unreadable(path: Self.displayPath(root), reason: "can't list folder")
        }

        let cutoff = now.addingTimeInterval(-retention)
        var seen = Set<String>()
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            // Files untouched for over a week can't hold events we need.
            if let modified = values.contentModificationDate, modified < cutoff { continue }
            seen.insert(url.path)
            readNewLines(url: url, size: UInt64(values.fileSize ?? 0), cutoff: cutoff)
        }

        files = files.filter { seen.contains($0.key) }
        events = events.filter { $0.value.timestamp >= cutoff }
        // Hand memory freed during parsing back to the system so the idle
        // footprint stays small after a large first scan.
        malloc_zone_pressure_relief(nil, 0)
    }

    /// Reads only bytes appended since the last scan. A file that shrank or
    /// was replaced (new inode) is read again from the start; de-duplication
    /// by id keeps that from double counting.
    private func readNewLines(url: URL, size: UInt64, cutoff: Date) {
        let inode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64) ?? 0
        var state = files[url.path] ?? FileState(inode: inode, offset: 0)
        if state.inode != inode || size < state.offset { state = FileState(inode: inode, offset: 0) }
        guard size > state.offset else { files[url.path] = state; return }

        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard lseek(fd, off_t(state.offset), SEEK_SET) >= 0 else { return }

        // One reusable buffer and in-place line scanning keep the first
        // scan from leaving fragmented, unreturnable heap behind (copying
        // chunks through Data cost ~7 MB of idle footprint). Only complete
        // lines are consumed; a partly written last line is read next time.
        let capacity = 256 * 1024
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 1)
        defer { buffer.deallocate() }
        var carry = Data()   // start of a line that continues into the next chunk

        while true {
            let count = read(fd, buffer.baseAddress, capacity)
            guard count > 0 else { break }
            var start = 0
            while start < count,
                  let hit = memchr(buffer.baseAddress! + start, 0x0A, count - start) {
                let end = buffer.baseAddress!.distance(to: hit)
                let piece = UnsafeRawBufferPointer(rebasing: buffer[start..<end])
                let lineLength = carry.count + piece.count
                if carry.isEmpty {
                    consume(line: piece, cutoff: cutoff)
                } else {
                    carry.append(contentsOf: piece)
                    carry.withUnsafeBytes { consume(line: $0, cutoff: cutoff) }
                    carry = Data()
                }
                state.offset += UInt64(lineLength + 1)
                start = end + 1
            }
            if start < count {
                carry.append(contentsOf: UnsafeRawBufferPointer(rebasing: buffer[start..<count]))
            }
        }
        files[url.path] = state
    }

    private func consume(line: UnsafeRawBufferPointer, cutoff: Date) {
        guard !line.isEmpty, let base = line.baseAddress else { return }
        // No copy: the Data only borrows the buffer for this call.
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        autoreleasepool {
            if let event = Self.parseLine(data), event.timestamp >= cutoff {
                events[event.id] = event
            }
        }
    }

    // MARK: - Pure helpers (unit tested)

    private static let usageMarker = Data("\"usage\"".utf8)
    private static let assistantMarker = Data("\"assistant\"".utf8)
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let whole = Date.ISO8601FormatStyle()

    /// Parses one log line into a usage event, or nil if it has none.
    /// Never throws: unknown shapes are skipped.
    static func parseLine(_ line: Data) -> UsageEvent? {
        // Cheap pre-filter: most lines (some near 1 MB) carry no usage.
        guard line.range(of: usageMarker) != nil,
              line.range(of: assistantMarker) != nil,
              let entry = try? JSONDecoder().decode(LogLine.self, from: line),
              entry.type == "assistant",
              let usage = entry.message?.usage,
              let stamp = entry.timestamp,
              let timestamp = (try? fractional.parse(stamp)) ?? (try? whole.parse(stamp)),
              let id = entry.message?.id ?? entry.requestId ?? entry.uuid
        else { return nil }

        let tokens = TokenCounts(input: usage.input_tokens ?? 0, output: usage.output_tokens ?? 0,
                                 cacheCreation: usage.cache_creation_input_tokens ?? 0,
                                 cacheRead: usage.cache_read_input_tokens ?? 0)
        let cost = entry.message?.model.map {
            LimitSplit.cost(model: $0, tokens: tokens, hourlyCacheWrites: usage.cache_creation?.ephemeral_1h_input_tokens ?? 0)
        }
        return UsageEvent(id: id, timestamp: timestamp, tokens: tokens, viaOpenCode: entry.entrypoint == "opencode", cost: cost ?? 0)
    }

    /// Only the fields we read. Decoding into this skips the (often huge)
    /// message content instead of building objects for all of it. Every
    /// field is optional and lossy, so a changed shape degrades to "no
    /// event" rather than an error.
    private struct LogLine: Decodable {
        var type: String?
        var timestamp: String?
        var requestId: String?
        var uuid: String?
        var entrypoint: String?
        var message: Message?

        struct Message: Decodable {
            var id: String?
            var model: String?
            var usage: Usage?

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = try? c.decodeIfPresent(String.self, forKey: .id)
                model = try? c.decodeIfPresent(String.self, forKey: .model)
                usage = try? c.decodeIfPresent(Usage.self, forKey: .usage)
            }
            enum CodingKeys: String, CodingKey { case id, model, usage }
        }

        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
            var cache_creation: CacheWrites?

            struct CacheWrites: Decodable { var ephemeral_1h_input_tokens: Int? }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                func int(_ k: CodingKeys) -> Int? { try? c.decodeIfPresent(Int.self, forKey: k) }
                input_tokens = int(.input_tokens)
                output_tokens = int(.output_tokens)
                cache_creation_input_tokens = int(.cache_creation_input_tokens)
                cache_read_input_tokens = int(.cache_read_input_tokens)
                cache_creation = try? c.decodeIfPresent(CacheWrites.self, forKey: .cache_creation)
            }
            enum CodingKeys: String, CodingKey {
                case input_tokens, output_tokens, cache_creation_input_tokens, cache_read_input_tokens, cache_creation
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            timestamp = try? c.decodeIfPresent(String.self, forKey: .timestamp)
            requestId = try? c.decodeIfPresent(String.self, forKey: .requestId)
            uuid = try? c.decodeIfPresent(String.self, forKey: .uuid)
            entrypoint = try? c.decodeIfPresent(String.self, forKey: .entrypoint)
            message = try? c.decodeIfPresent(Message.self, forKey: .message)
        }
        enum CodingKeys: String, CodingKey { case type, timestamp, requestId, uuid, entrypoint, message }
    }

    /// The session block that contains `now`, if any. Events must be sorted.
    static func currentSession(events: [UsageEvent], now: Date) -> (start: Date, end: Date, tokens: TokenCounts)? {
        var block: (start: Date, end: Date, tokens: TokenCounts)?
        for event in events where event.timestamp <= now {
            if let current = block, event.timestamp < current.end {
                block?.tokens = current.tokens + event.tokens
            } else {
                let start = floorToHour(event.timestamp)
                block = (start, start.addingTimeInterval(sessionLength), event.tokens)
            }
        }
        guard let block, now < block.end else { return nil }
        return block
    }

    static func weeklyTokens(events: [UsageEvent], now: Date) -> TokenCounts {
        let from = now.addingTimeInterval(-weekLength)
        return events.filter { $0.timestamp > from && $0.timestamp <= now }.reduce(TokenCounts(), { $0 + $1.tokens })
    }

    static func snapshot(events: [UsageEvent], now: Date, limits: LocalLimits) -> UsageSnapshot {
        let session = currentSession(events: events, now: now)
        let sessionTotal = session?.tokens.new ?? 0
        let weeklyTotal = weeklyTokens(events: events, now: now).new

        func percent(_ used: Int, _ limit: Int) -> Double? {
            limit > 0 ? Double(used) / Double(limit) * 100 : nil
        }

        return UsageSnapshot(
            sessionUsedPercent: percent(sessionTotal, limits.sessionTokens),
            sessionResetsAt: session?.end,
            weeklyUsedPercent: percent(weeklyTotal, limits.weeklyTokens),
            weeklyResetsAt: nil,   // rolling window: there is no single reset
            fetchedAt: now,
            source: "Local logs",
            sessionTokens: sessionTotal,
            weeklyTokens: weeklyTotal,
            isLocalEstimate: true
        )
    }

    static func floorToHour(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }

    private static func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }
}
