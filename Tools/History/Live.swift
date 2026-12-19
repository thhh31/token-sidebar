import Foundation

enum Period: Int, CaseIterable, Codable {
    case today = 1, week = 7, month = 30
    var title: String { self == .today ? "Today" : "Last \(rawValue) days" }
}


struct TokenCounts: Equatable {
    var input = 0
    var output = 0
    var read = 0
    var write = 0
    var longWrite = 0
    var total: Int { input + output + read + write }

    // Streaming updates refine the same request, including its cache breakdown.
    func merged(_ b: Self) -> Self {
        Self(input: max(input, b.input), output: max(output, b.output),
             read: max(read, b.read), write: max(write, b.write), longWrite: max(longWrite, b.longWrite))
    }
}

struct RequestUsage {
    let date: Date
    let model: String
    var counts: TokenCounts
    var id: String
    var reported: Decimal?
    var fast = false
}

enum Pricing {
    struct Rate {
        let threshold: Int
        let input, output: Decimal
        let read, write, long: Decimal?
    }
    static let table: [String: [Rate]] = {
        var result = [String: [Rate]]()
        for row in bundledPrices.split(separator: "\n") {
            let parts = row.split(separator: " ").map(String.init)
            func price(_ i: Int) -> Decimal? { Decimal(string: parts[i], locale: Locale(identifier: "en_US_POSIX")) }
            guard parts.count == 8, let threshold = Int(parts[1]), let input = price(3), let output = price(4) else { continue }
            let rate = Rate(threshold: threshold * 1000, input: input, output: output,
                            read: price(5), write: price(6), long: price(7))
            result[parts[0] + ":" + parts[2], default: []].append(rate)
        }
        return result
    }()

    static func rate(_ request: RequestUsage) -> Rate? {
        let tier = request.fast ? ":fast" : ":standard"
        let context = request.counts.total - request.counts.output
        if let prices = table[request.model + tier] {
            return prices.last { $0.threshold == 0 || context > $0.threshold }
        }
        var name = request.model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if name.hasPrefix("claude-") { name = name.replacingOccurrences(of: ".", with: "-") }
        let base = name.replacing(/-(?:high|medium|low|extra-low|tiered|thinking|[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2})$/, with: "")
        let c = request.counts
        for key in [name, base, base + "-preview"] {
            let rates = (request.fast ? table[key + ":fast"] : nil) ?? table[key + ":standard"]
            if let rate = rates?.last(where: { $0.threshold == 0 || c.input + c.read + c.write > $0.threshold }) {
                return rate
            }
        }
        return nil
    }

    static func cost(_ item: RequestUsage) -> Decimal? {
        if let amount = item.reported { return amount }
        guard let r = rate(item) else { return nil }
        let c = item.counts
        let base = Decimal(c.input) * r.input + Decimal(c.output) * r.output
        let read = Decimal(c.read) * (r.read ?? r.input)
        let write = Decimal(c.write - c.longWrite) * (r.write ?? r.input)
        let long = Decimal(c.longWrite) * (r.long ?? r.write ?? r.input)
        return (base + read + write + long) / 1_000_000
    }
}

struct ProviderReport {
    var usage = Usage()
    var models: [String: Usage] = [:]
    var issue: String?
    var available: Bool { issue == nil }
    var status: String { issue ?? (!usage.priced ? "Missing prices" : usage.tokens == 0 ? "No usage" : usage.compact) }

    init(issue: String? = nil) { self.issue = issue }

    init(records: [RequestUsage], since: Date, until: Date) {
        var unique = [String: RequestUsage]()
        for request in records {
            if var prior = unique[request.id] {
                prior.counts = prior.counts.merged(request.counts)
                if let amount = request.reported { prior.reported = max(prior.reported ?? 0, amount) }
                unique[request.id] = prior
            } else { unique[request.id] = request }
        }
        for item in unique.values where item.date >= since && item.date <= until && item.counts.total > 0 {
            var row = Usage()
            row.usd = true
            row.tokens = item.counts.total
            if let price = Pricing.cost(item) { row.spent = price } else { row.priced = false }
            usage = usage + row
            models[item.model, default: Usage()] = models[item.model, default: Usage()] + row
        }
    }
}

struct LiveReport {
    var period: Period
    var readAt: Date
    var providers = [Provider: ProviderReport]()
}

struct Locations {
    let home: URL
    let env: [String: String]
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         env: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        self.env = env
    }
    func roots(_ provider: Provider) -> [URL] {
        func configured(_ key: String) -> URL? {
            guard let path = env[key], !path.isEmpty else { return nil }
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        switch provider {
        case .codex:
            let base = configured("CODEX_HOME") ?? home.appending(path: ".codex")
            return ["sessions", "archived_sessions"].map { base.appending(path: $0) }
        case .claude:
            return [(configured("CLAUDE_CONFIG_DIR") ?? home.appending(path: ".claude")).appending(path: "projects")]
        case .antigravity:
            let bases = [".gemini/antigravity", ".gemini/antigravity-cli", ".config/antigravity"].map { home.appending(path: $0) }
            return (configured("ANTIGRAVITY_DATA_DIR").map { [$0] } ?? bases).map {
                $0.lastPathComponent == "conversations" ? $0 : $0.appending(path: "conversations")
            }
        case .copilot, .gemini, .opencode, .amp, .custom:
            return []
        }
    }
}

enum ReadIssue: Error { case unreadable, compressed, unsupported, corrupt }

/// The cache never contains message text. Only changed files are reopened.
actor LocalReaders {
    private let locations: Locations
    private var cache = [URL: FileScan]()
    private var summaries = [Provider: (Date, [URL: Stamp], ProviderReport)]()
    init(locations: Locations = Locations()) { self.locations = locations }

    func scan(_ period: Period, now: Date = .now, calendar: Calendar = .current) throws -> LiveReport {
        let since = calendar.date(byAdding: .day, value: 1-period.rawValue, to: calendar.startOfDay(for: now))!
        var result = LiveReport(period: period, readAt: now)
        var used = Set<URL>()
        for provider in Provider.defaultVisible {
            try Task.checkCancellation()
            do {
                let roots = locations.roots(provider)
                let files = try discover(roots, provider)
                guard !files.isEmpty else {
                    result.providers[provider] = ProviderReport(issue: "No local history")
                    continue
                }
                var filesRead = [URL: Stamp]()
                var issue: String?
                for file in files {
                    try Task.checkCancellation()
                    do {
                        let stamp = try Stamp(file)
                        guard stamp.modified >= since else { continue }
                        used.insert(file)
                        filesRead[file] = stamp
                        if cache[file]?.stamp != stamp {
                            let next = try FileScan(file, provider, stamp, previous: cache[file])
                            cache[file] = next
                        }
                        if let scanned = cache[file] {
                            if scanned.invalid { issue = "Incomplete history" }
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch ReadIssue.compressed { issue = "Zstd unavailable" }
                    catch ReadIssue.unsupported { issue = "Unknown format" }
                    catch { issue = "Read failed" }
                }
                if issue == nil, let cached = summaries[provider], cached.0 == since, cached.1 == filesRead {
                    result.providers[provider] = cached.2
                    continue
                }
                let records = files.flatMap { filesRead[$0] == nil ? [] : (cache[$0]?.records ?? []) }
                var summary = ProviderReport(records: records, since: since, until: now)
                summary.issue = issue
                if issue == nil && !records.contains(where: { $0.date > now }) {
                    summaries[provider] = (since, filesRead, summary)
                } else {
                    summaries[provider] = nil
                }
                result.providers[provider] = summary
            } catch is CancellationError { throw CancellationError() }
            catch { result.providers[provider] = ProviderReport(issue: "Access failed") }
        }
        cache = cache.filter { used.contains($0.key) }
        return result
    }

    private func discover(_ roots: [URL], _ provider: Provider) throws -> [URL] {
        let fm = FileManager.default
        var paths = Set<URL>()
        for root in roots {
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else { continue }
            let recursive = provider == .codex || provider == .claude
            let options: FileManager.DirectoryEnumerationOptions = recursive ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            var failed = false
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey,.isSymbolicLinkKey],
                                             options: options, errorHandler: { _,_ in failed = true; return true }) else { throw ReadIssue.unreadable }
            for case let file as URL in walker {
                let name = file.lastPathComponent
                let matches = recursive ? (name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zst"))
                  : (name.hasSuffix(".db") && name != "conversation_summaries.db")
                if matches {
                    let info = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
                    if info.isRegularFile == true && info.isSymbolicLink != true { paths.insert(file) }
                }
            }
            if failed { throw ReadIssue.unreadable }
        }
        return paths.sorted { $0.path < $1.path }
    }
}

struct Stamp: Equatable {
    let modified: Date
    let size: Int
    let inode: UInt64
    var walSize: Int?
    init(_ url: URL) throws {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: url.path)
        size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let date = attrs[.modificationDate] as? Date ?? .distantPast
        let wal = url.pathExtension == "db" ? try? fm.attributesOfItem(atPath: url.path + "-wal") : nil
        walSize = (wal?[.size] as? NSNumber)?.intValue
        modified = max(date, wal?[.modificationDate] as? Date ?? .distantPast)
    }
}
