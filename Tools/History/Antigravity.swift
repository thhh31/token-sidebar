import Foundation
import SQLite3

// Decode only the numbered metadata fields used for billing. No conversation
// payloads, local service endpoints or sign-in data are needed.
private struct Wire {
    var numbers = [Int: Int]()
    var fields = [Int: [Data]]()
    init(_ bytes: Data, _ wanted: Set<Int>) throws {
        var index = bytes.startIndex
        func integer() throws -> UInt64 {
            var n: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard index < bytes.endIndex else { throw ReadIssue.corrupt }
                let value = bytes[index]
                index += 1
                n |= UInt64(value & 127) << shift
                if value < 128 { return n }
            }
            throw ReadIssue.corrupt
        }
        while index < bytes.endIndex {
            let tag = try integer()
            let key = Int(tag >> 3)
            guard key > 0 else { throw ReadIssue.corrupt }
            switch tag & 7 {
            case 0:
                let value = try integer()
                if wanted.contains(key), let n = Int(exactly: value) { numbers[key] = n }
            case 1: index += 8
            case 2:
                let length = try integer()
                guard length <= bytes.endIndex - index else { throw ReadIssue.corrupt }
                let end = index + Int(length)
                if wanted.contains(key) { fields[key, default: []].append(bytes[index..<end]) }
                index = end
            case 5: index += 4
            default: throw ReadIssue.corrupt
            }
            guard index <= bytes.endIndex else { throw ReadIssue.corrupt }
        }
    }
    func nested(_ key: Int, _ wanted: Set<Int>) throws -> Wire { try Wire(fields[key]?.first ?? Data(), wanted) }
    func value(_ key: Int) -> Int { min(numbers[key] ?? 0, 1_000_000_000_000) }
    func text(_ key: Int) -> String {
        guard let bytes = fields[key]?.first, bytes.count <= 256 else { return "" }
        return String(data: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    var timestamp: Date? {
        guard value(1) > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(value(1)) + Double(value(2)) / 1e9)
    }
}

private let modelIDs: [Int: String] = [
    246:"gemini-2.5-pro",312:"gemini-2.5-flash",313:"gemini-2.5-flash",329:"gemini-2.5-flash",
    330:"gemini-2.5-flash-lite",281:"claude-sonnet-4",282:"claude-sonnet-4",290:"claude-opus-4",291:"claude-opus-4",
    333:"claude-sonnet-4-5",334:"claude-sonnet-4-5",340:"claude-haiku-4-5",341:"claude-haiku-4-5",
    1026:"claude-opus-4-6",1035:"claude-sonnet-4-6",1402:"claude-opus-5-5",
    1016:"gemini-3.1-pro",1036:"gemini-3.1-pro",1037:"gemini-3.1-pro",1018:"gemini-3-flash-preview",
    1084:"gemini-3-flash-preview",1047:"gemini-3-flash-preview",1050:"gemini-3.1-flash-lite",
    1020:"gemini-3.5-flash",1132:"gemini-3.5-flash",1133:"gemini-3.5-flash",1187:"gemini-3.5-flash",
    1071:"gemini-3.6-flash",1072:"gemini-3.6-flash",1073:"gemini-3.6-flash",1196:"gemini-3.6-flash",1266:"gemini-3.6-flash",
    1298:"gemini-3.7-flash",1299:"gemini-3.7-flash",1300:"gemini-3.7-flash",1301:"gemini-3.7-flash",
    1318:"gemini-3.8-flash",1319:"gemini-3.8-flash",1320:"gemini-3.8-flash",1322:"gemini-3.8-flash",
    1417:"gemini-4-argon",1418:"gemini-4-argon",1419:"gemini-4-argon",1427:"gemini-4-carbon",1437:"gemini-4-carbon",
    1525:"gemini-4-hydrogen",1526:"gemini-4-hydrogen",1527:"gemini-4-hydrogen",1532:"gemini-4-neon",1533:"gemini-4-neon"
]

extension Database {
    func antigravity(session: String) throws -> [RequestUsage] {
        let tables = try tables()
        guard tables.contains("steps") || tables.contains("gen_metadata") else { throw ReadIssue.unsupported }
        var fallback: Date?
        var rows = [RequestUsage]()
        var aliases = [String:String]()
        func blob(_ stmt: OpaquePointer, _ col: Int32) -> Data {
            guard let p = sqlite3_column_blob(stmt, col) else { return Data() }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, col)))
        }
        if tables.contains("trajectory_metadata_blob") {
            try query("SELECT data FROM trajectory_metadata_blob") { row in
                fallback = try Wire(blob(row, 0), [2]).nested(2, [1,2]).timestamp
            }
        }
        for step in [true, false] {
            let table = step ? "steps" : "gen_metadata"
            guard tables.contains(table) else { continue }
            try query("SELECT idx, \(step ? "metadata" : "data") FROM \(table)") { row in
                let bytes = blob(row, 1)
                let meta = try step ? Wire(bytes, [1,8,9,24,28]) : Wire(bytes, [1]).nested(1, [3,4,9,17,19,21])
                let model = try step ? meta.nested(24, [1,8,12]) : meta
                let primary = model.value(step ? 1 : 3)
                let names = [model.text(step ? 12 : 19), model.text(step ? 8 : 21)].map {
                    $0.lowercased().replacing(/\s*\(([^)]*)\)$/, with: { "-" + $0.1 }).replacingOccurrences(of: " ", with: "-")
                }
                let timestamp = try step ? (meta.nested(8,[1,2]).timestamp ?? meta.nested(1,[1,2]).timestamp)
                    : meta.nested(9,[4]).nested(4,[1,2]).timestamp
                var calls = meta.fields[step ? 9 : 4] ?? []
                for retry in meta.fields[step ? 28 : 17] ?? [] {
                    calls += try Wire(retry, [2]).fields[2] ?? []
                }
                for (i, bytes) in calls.enumerated() {
                    let usage = try Wire(bytes, [1,2,3,4,5,7,9,10,11,12])
                    let counts = TokenCounts(input: usage.value(2), output: max(usage.value(3), usage.value(9)+usage.value(10)),
                                             read: usage.value(5), write: usage.value(4))
                    guard counts.total > 0 else { continue }
                    guard let time = timestamp ?? fallback else { throw ReadIssue.unsupported }
                    let number = usage.value(1) == 0 ? primary : usage.value(1)
                    let label = primary != 0 && number != primary ? nil : names.first { $0.hasPrefix("gemini-") || $0.hasPrefix("claude-") || $0.hasPrefix("gpt-") }
                    let name = label ?? modelIDs[number] ?? "model-\(number)"
                    let keys = [11,12,7].compactMap { k in usage.text(k).isEmpty ? nil : "\(k):\(usage.text(k))" }
                    let key = keys.compactMap { aliases[$0] }.first ?? keys.first ?? "\(session):\(sqlite3_column_int64(row,0)):\(i):\(number)"
                    for alias in keys { aliases[alias] = key }
                    rows.append(RequestUsage(date: time, model: name, counts: counts, id: key))
                }
            }
        }
        return rows
    }
}
