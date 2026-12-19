import Foundation
import SQLite3
#if canImport(CZstd)
import CZstd
#endif

@main enum ReaderChecks {
    static func database(_ url: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw ReadIssue.unreadable }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw ReadIssue.corrupt }
    }

    static func main() async throws {
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let locations = Locations(home: home, env: [:])
        defer { try? FileManager.default.removeItem(at: home) }
        for provider in Provider.defaultVisible {
            for root in locations.roots(provider) {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }
        }
        let reader = LocalReaders(locations: locations)
        let time = "2026-01-03T12:00:00.000Z"
        let now = try Date("2026-01-03T18:00:00Z", strategy: .iso8601)
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let codex = locations.roots(.codex)[0].appending(path: "session.jsonl")
        let tokens = #"{"input_tokens":100,"cached_input_tokens":70,"cache_write_input_tokens":5,"output_tokens":30,"reasoning_output_tokens":18,"total_tokens":130}"#
        let start = """
        {"type":"session_meta","payload":{"id":"session"}}
        {"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}
        """
        let request = """
        {"type":"token_usage_record","timestamp":"\(time)","payload":{"response_id":"r1","usage":\(tokens)}}
        """
        let snapshot = """
        {"type":"event_msg","timestamp":"\(time)","payload":{"type":"token_count","info":{"total_token_usage":\(tokens),"last_token_usage":\(tokens)}}}
        """
        let log = [start,request,request,snapshot,snapshot].joined(separator: "\n") + "\n"
        try Data(log.utf8).write(to: codex)
        #if canImport(CZstd)
        let packed = locations.roots(.codex)[1].appending(path: "session.jsonl.zst")
        let source = Data((log + request.replacingOccurrences(of: "r1", with: "z1") + "\n").utf8)
        var compressed = Data(count: ZSTD_compressBound(source.count))
        let length = compressed.withUnsafeMutableBytes { dest in
            source.withUnsafeBytes { src in ZSTD_compress(dest.baseAddress, dest.count, src.baseAddress, src.count, 1) }
        }
        try compressed.prefix(length).write(to: packed)
        let archivedTokens = 130
        #else
        let archivedTokens = 0
        #endif

        let claude = locations.roots(.claude)[0].appending(path: "messages.jsonl")
        func message(_ output: Int) -> String {
            """
            {"type":"assistant","timestamp":"\(time)","requestId":"req","message":{"id":"msg","model":"claude-opus-5-5","usage":{"input_tokens":9,"cache_creation_input_tokens":2,"cache_read_input_tokens":7,"output_tokens":\(output)}}}
            """
        }
        try Data((message(1) + "\n" + message(4) + "\n").utf8).write(to: claude)
        let gravity = locations.roots(.antigravity)[0].appending(path: "agent.db")
        func varint(_ n: Int) -> [UInt8] {
            n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + varint(n >> 7)
        }
        func field(_ n: Int, _ data: [UInt8]) -> [UInt8] { varint(8*n+2) + varint(data.count) + data }
        func hex(_ data: [UInt8]) -> String { data.map { String(format: "%02x", $0) }.joined() }
        let metadata = [UInt8(8)] + varint(Int(now.timeIntervalSince1970))
        let usage: [UInt8] = [16,9,24,1,32,2,40,5,72,3,80,2,90,1,97]
        let step = field(8, metadata) + field(9, usage) + field(24, field(12, Array("gemini-3.5-flash".utf8)))
        let gen = field(1,field(4,usage) + field(9,field(4,metadata)))
        try database(gravity, sql: """
        CREATE TABLE steps(idx INTEGER,metadata BLOB);
        INSERT INTO steps VALUES(1,X'\(hex(step))');
        CREATE TABLE gen_metadata(idx INTEGER,data BLOB);
        INSERT INTO gen_metadata VALUES(1,X'\(hex(gen))');
        """)
        let rects = Pointer.regions(stage: .strip, selected: .antigravity)
        assert(rects.contains { $0.0 == .ring(.antigravity) && $0.1.midY == Layout.canvas.height/2 - 98 })
        let first = try await reader.scan(.today, now: now, calendar: calendar)
        let live = Snapshot(rows: Provider.defaultVisible.map { first.providers[$0]!.usage })
        assert(live.rows.map(\.tokens) == [130 + archivedTokens,22,21])
        assert(live[.codex].spent == Decimal(string: "0.001478")! * Decimal(1 + archivedTokens / 130))
        assert(live[.antigravity].tokens == 21)
        assert(live.total.usd && live.total.available && live.total.priced)
        let tail = Data(request.replacingOccurrences(of: "r1", with: "r2").utf8)
        let handle = try FileHandle(forWritingTo: codex)
        try handle.seekToEnd()
        try handle.write(contentsOf: tail.prefix(100))
        let partial = try await reader.scan(.today, now: now, calendar: calendar)
        assert(partial.providers[.codex]?.usage.tokens == 130 + archivedTokens)
        try handle.write(contentsOf: tail.dropFirst(100))
        try handle.close()
        let next = try await reader.scan(.today, now: now, calendar: calendar)
        assert(next.providers[.codex]?.usage.tokens == 260 + archivedTokens)
        let legacy = locations.roots(.codex)[0].appending(path: "legacy.jsonl")
        let old = [start.replacingOccurrences(of: "session\"", with: "old\""),snapshot,snapshot].joined(separator:"\n")
        try Data(old.utf8).write(to: legacy)
        let again = try await reader.scan(.today, now: now, calendar: calendar)
        assert(again.providers[.codex]?.usage.tokens == 390 + archivedTokens)
        let tomorrow = try await reader.scan(.today, now: now.addingTimeInterval(86400), calendar: calendar)
        assert(tomorrow.providers.values.allSatisfy { $0.usage.tokens == 0 })
        let unpriced = ProviderReport(records: [RequestUsage(date: now, model: "unpriced", counts: TokenCounts(input: 10), id: "a")], since: now, until: now)
        assert(!unpriced.usage.priced && unpriced.usage.tokens == 10 && unpriced.usage.money(0) == "—")
        print("All three native readers, transcript deduplication, SQLite formats, partial appends, prices and rollover passed.")
    }
}
