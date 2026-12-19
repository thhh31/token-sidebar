import Foundation
#if canImport(CZstd)
import CZstd
#endif

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func string(_ key: String) -> String { self[key] as? String ?? "" }
    func count(_ key: String) -> Int {
        guard let n = self[key] as? Int, (0...1_000_000_000_000).contains(n) else { return 0 }
        return n
    }
    func price(_ key: String) -> Decimal? {
        guard let n = self[key] as? NSNumber, n.doubleValue.isFinite, n.doubleValue > 0 else { return nil }
        return Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX"))
    }
}
private func date(_ string: String) -> Date? {
    (try? Date(string, strategy: .iso8601.time(includingFractionalSeconds: true))) ?? (try? Date(string, strategy: .iso8601))
}

private struct CodexState {
    var session = ""
    var model = ""
    var ledger = false
    var fast = false
    var last: Int?
    var fork: Date?
    var seenMeta = false
    var anonymous: [RequestUsage] = []

    mutating func parse(_ json: Object, fallback: String) -> [RequestUsage] {
        let p = json.object("payload")
        let type = json.string("type")
        switch type {
        case "session_meta":
            guard !seenMeta else { return [] }
            seenMeta = true
            session = p.string("id").isEmpty ? p.string("session_id") : p.string("id")
            if p["forked_from_id"] is String { fork = date(json.string("timestamp")) }
            return []
        case "turn_context":
            if !p.string("model").isEmpty { model = p.string("model") }
            ledger = false
            return []
        default: break
        }
        if p.string("type") == "thread_settings_applied" {
            fast = ["fast","priority"].contains(p.object("thread_settings").string("service_tier"))
            return []
        }
        let identified = type == "token_usage_record"
        guard identified || p.string("type") == "token_count", let timestamp = date(json.string("timestamp")) else { return [] }
        let info = p.object("info")
        let cumulative = info.object("total_token_usage").count("total_tokens")
        if let anchor = fork {
            if timestamp.timeIntervalSince(anchor) < 1 {
                fork = timestamp
                if cumulative > 0 { last = cumulative }
                return []
            }
            fork = nil
        }
        let usage = identified ? p.object("usage") : info.object("last_token_usage")
        let input = usage.count("input_tokens")
        let read = usage.count("cached_input_tokens")
        let write = usage.count("cache_write_input_tokens")
        guard input >= read + write else { return [] }
        let c = TokenCounts(input: input-read-write, output: usage.count("output_tokens"), read: read, write: write)
        let name = p.string("model").isEmpty ? model : p.string("model")
        let prefix = session.isEmpty ? fallback : session
        let key = p.string("response_id")
        if identified {
            guard c.total > 0 else { return [] }
            let id = key.isEmpty ? json.string("timestamp") + ":\(anonymous.count)" : key
            let request = RequestUsage(date: timestamp, model: name.isEmpty ? "Unknown" : name, counts: c,
                                       id: prefix + ":" + id, fast: fast)
            if key.isEmpty { anonymous.append(request); ledger = false; return [] }
            ledger = true
            defer { anonymous.removeAll() }
            return anonymous + [request]
        }
        // Never bill a context snapshot on top of its request records. On older
        // sessions, only the last request belongs to this timestamp.
        guard !info.isEmpty else { return [] }
        let previous = last
        if cumulative > 0 { last = cumulative }
        defer { anonymous.removeAll() }
        guard !ledger, c.total > 0, cumulative == 0 || cumulative != previous else { return [] }
        if !anonymous.isEmpty && anonymous.last?.counts == c &&
            anonymous.reduce(0, { $0 + $1.counts.total }) == cumulative - (previous ?? 0) { return anonymous }
        if let previous, cumulative > 0 && cumulative < previous && cumulative != c.total { return [] }
        return [RequestUsage(date: timestamp, model: name.isEmpty ? "Unknown" : name, counts: c,
                             id: prefix + ":" + json.string("timestamp") + ":\(cumulative)", fast: fast)]
    }
}

private func claude(_ json: Object, fallback: String) -> [RequestUsage] {
    guard json.string("type") == "assistant", let timestamp = date(json.string("timestamp")) else { return [] }
    let message = json.object("message")
    let model = message.string("model")
    guard !model.isEmpty, model != "<synthetic>" else { return [] }
    let usage = message.object("usage")
    let identity = message.string("id") + ":" + json.string("requestId")
    let id = identity == ":" ? fallback : identity
    func counts(_ item: Object) -> TokenCounts {
        let write = item.count("cache_creation_input_tokens")
        return TokenCounts(input: item.count("input_tokens"), output: item.count("output_tokens"),
                           read: item.count("cache_read_input_tokens"), write: write,
                           longWrite: min(write, item.object("cache_creation").count("ephemeral_1h_input_tokens")))
    }
    var rows = [RequestUsage(date: timestamp, model: model, counts: counts(usage), id: id,
                             reported: json.price("costUSD"), fast: usage.string("speed") == "fast")]
    for (index, item) in (usage["iterations"] as? [Object] ?? []).enumerated()
        where item.string("type") == "advisor_message" && !item.string("model").isEmpty {
        rows.append(RequestUsage(date: timestamp, model: item.string("model"), counts: counts(item),
                                 id: id + ":advisor:\(index)"))
    }
    return rows
}

struct FileScan {
    let stamp: Stamp
    var records = [RequestUsage]()
    var invalid = false
    private var state = CodexState()
    private var offset = 0
    private var guardBytes = Data()
    private var incomplete = 0

    init(_ url: URL, _ provider: Provider, _ current: Stamp, previous: FileScan?) throws {
        stamp = current
        if provider == .antigravity {
            let db = try Database(url)
            records = try db.antigravity(session: url.lastPathComponent)
            return
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let packed = url.pathExtension == "zst"
        if !packed, let prior = previous, current.inode == prior.stamp.inode,
           current.size > prior.stamp.size, prior.offset > 0 {
            try handle.seek(toOffset: UInt64(prior.offset - prior.guardBytes.count))
            if try handle.read(upToCount: prior.guardBytes.count) == prior.guardBytes {
                state = prior.state
                records = Array(prior.records.dropLast(prior.incomplete))
                offset = prior.offset
                invalid = prior.invalid
            } else { try handle.seek(toOffset: 0) }
        }
        let filename = url.deletingPathExtension().lastPathComponent
        var carry = Data()
        var skipping = false
        let limit = 32 * 1024 * 1024
        func consume(_ data: Data) throws {
            try Task.checkCancellation()
            var start = data.startIndex
            while start < data.endIndex {
                let end = data[start...].firstIndex(of: 10) ?? data.endIndex
                if carry.count + end - start > limit { skipping = true; carry.removeAll() }
                if !skipping { carry.append(data[start..<end]) }
                if end == data.endIndex { break }
                if !skipping {
                    parse(carry, provider, filename)
                } else { invalid = true }
                let length = end - start + 1
                offset += length + max(0, carry.count - length + 1)
                carry.removeAll(keepingCapacity: true)
                start = end + 1
                skipping = false
            }
        }
        if packed {
            #if canImport(CZstd)
            guard let stream = ZSTD_createDStream() else { throw ReadIssue.compressed }
            defer { ZSTD_freeDStream(stream) }
            ZSTD_initDStream(stream)
            var remaining = 1
            var buffer = Data(count: 512 * 1024)
            while let chunk = try handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
                try chunk.withUnsafeBytes { bytes in
                    var input = ZSTD_inBuffer(src: bytes.baseAddress, size: bytes.count, pos: 0)
                    while input.pos < input.size {
                        let length = try buffer.withUnsafeMutableBytes { raw in
                            var output = ZSTD_outBuffer(dst: raw.baseAddress, size: raw.count, pos: 0)
                            remaining = ZSTD_decompressStream(stream, &output, &input)
                            guard ZSTD_isError(remaining) == 0 else { throw ReadIssue.corrupt }
                            return output.pos
                        }
                        try consume(buffer.prefix(length))
                    }
                }
            }
            if remaining != 0 { throw ReadIssue.corrupt }
            #else
            throw ReadIssue.compressed
            #endif
        } else {
            var remaining = current.size - offset
            while remaining > 0, let chunk = try handle.read(upToCount: min(remaining, 524288)), !chunk.isEmpty {
                try consume(chunk)
                remaining -= chunk.count
            }
            offset = current.size - remaining - carry.count
            let length = min(offset, 256)
            try handle.seek(toOffset: UInt64(offset - length))
            guardBytes = try handle.read(upToCount: length) ?? Data()
        }
        // A complete last record without a newline may still be appended to.
        if !carry.isEmpty {
            let previousState = state
            let before = records.count
            let wasInvalid = invalid
            parse(carry, provider, filename)
            state = previousState
            incomplete = records.count - before
            invalid = wasInvalid
        }
    }

    private mutating func parse(_ data: Data, _ provider: Provider, _ file: String) {
        let prefix = data.prefix(512)
        if provider == .codex {
            guard ["\"token_usage_record\"","\"token_count\"","\"turn_context\"","\"session_meta\"","\"thread_settings_applied\""]
                .contains(where: { prefix.range(of: Data($0.utf8)) != nil }) else { return }
        } else if data.range(of: Data("\"usage\"".utf8)) == nil { return }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object else {
            invalid = true
            return
        }
        let items = provider == .codex ? state.parse(object, fallback: file)
            : claude(object, fallback: file + ":\(offset)")
        records.append(contentsOf: items)
    }
}
