import Foundation
import SQLite3

enum SessionStatus: String, Sendable {
    case running = "In progress"
    case updating = "Updating"
    case recent = "Recent"
}

struct SessionPreview: Identifiable, Sendable {
    let provider: Provider
    let key: String
    let project: String?
    let title: String?
    let activity: String?
    let excerpt: String?
    let updated: Date
    let status: SessionStatus

    var id: String { "\(provider.rawValue):\(key)" }
}

struct SessionHistory: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var environment = ProcessInfo.processInfo.environment

    func read(providers: [Provider], now: Date = .now) throws -> [SessionPreview] {
        let cutoff = now.addingTimeInterval(-86_400)
        var sessions: [SessionPreview] = []
        for provider in providers {
            try Task.checkCancellation()
            let candidates: [SessionPreview]
            switch provider {
            case .codex: candidates = try codex(cutoff: cutoff, now: now)
            case .claude: candidates = try claude(cutoff: cutoff, now: now)
            case .antigravity: candidates = try antigravity(cutoff: cutoff, now: now)
            case .copilot: candidates = try copilot(cutoff: cutoff, now: now)
            case .gemini: candidates = try gemini(cutoff: cutoff, now: now)
            case .opencode: candidates = try opencode(cutoff: cutoff, now: now)
            case .amp: candidates = try amp(cutoff: cutoff, now: now)
            case .custom: candidates = []
            }
            var seen = Set<String>()
            sessions += candidates.filter { $0.updated >= cutoff }.sorted(by: Self.precedes)
                .filter { seen.insert($0.id).inserted }.prefix(4)
        }
        return sessions.sorted(by: Self.precedes)
    }

    private static func precedes(_ first: SessionPreview, _ second: SessionPreview) -> Bool {
        let firstActive = first.status != .recent
        let secondActive = second.status != .recent
        if firstActive != secondActive { return firstActive }
        if first.updated != second.updated { return first.updated > second.updated }
        return first.id < second.id
    }

    private func directory(_ key: String, fallback: String) -> URL {
        guard let value = environment[key], !value.isEmpty else { return home.appending(path: fallback) }
        return URL(fileURLWithPath: (value as NSString).expandingTildeInPath, isDirectory: true)
    }

    private func files(_ directory: URL, matching predicate: (URL) -> Bool) -> [URL] {
        let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        return (entries ?? []).filter(predicate)
    }

    private func codex(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("CODEX_HOME", fallback: ".codex")
        let sessions = root.appending(path: "sessions").resolvingSymlinksInPath()
        let indices = files(root) { $0.lastPathComponent.hasPrefix("state_") && $0.pathExtension == "sqlite" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
        for file in indices.prefix(2) {
            guard let db = PreviewDatabase(file) else { continue }
            let columns = db.columns("threads")
            guard ["id", "cwd", "title", "updated_at", "archived", "rollout_path", "source"].allSatisfy(columns.contains) else { continue }
            let name = columns.contains("name") ? "COALESCE(NULLIF(name, ''), title)" : "title"
            let time = columns.contains("updated_at_ms") ? "COALESCE(updated_at_ms, updated_at * 1000)" : "updated_at * 1000"
            return try db.rows("""
                SELECT id, cwd, substr(\(name), 1, 200), \(time), rollout_path
                FROM threads WHERE archived = 0 AND instr(source, 'subagent') = 0
                    AND \(time) >= \(Self.milliseconds(cutoff))
                ORDER BY \(time) DESC LIMIT 12
                """) { row in
                    guard let key = row.text(0), let indexedAt = row.date(3) else { return nil }
                    // A stale or imported index may point outside this Codex home.
                    // Keep the summary, but only preview transcripts in its sessions folder.
                    let tail = try row.text(4).flatMap { path -> TailActivity? in
                        guard path.hasPrefix("/") else { return nil }
                        let file = URL(fileURLWithPath: path, isDirectory: false)
                        guard file.resolvingSymlinksInPath().path.hasPrefix(sessions.path + "/") else { return nil }
                        return try TailActivity.read(file, provider: .codex)
                    }
                    let latest = tail?.updated ?? indexedAt
                    return SessionPreview(provider: .codex, key: key,
                                          project: Self.project(tail?.cwd ?? row.text(1)),
                                          title: Self.preview(row.text(2), limit: 90), activity: tail?.activity,
                                          excerpt: tail?.excerpt, updated: latest, status: tail?.status(at: now) ?? .recent)
                } ?? []
        }
        return []
    }

    private func claude(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("CLAUDE_CONFIG_DIR", fallback: ".claude").appending(path: "projects")
        var candidates: [(URL, Date)] = []
        for project in files(root, matching: { _ in true }) {
            try Task.checkCancellation()
            guard let info = try? project.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink != true else { continue }
            for file in files(project, matching: { $0.pathExtension == "jsonl" }) {
                guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true,
                      let modified = info.contentModificationDate, modified >= cutoff else { continue }
                candidates.append((file, modified))
            }
        }
        return try candidates.sorted { $0.1 > $1.1 }.prefix(16).compactMap { file, _ in
            guard let tail = try TailActivity.read(file, provider: .claude), let updated = tail.updated else { return nil }
            return SessionPreview(provider: .claude, key: file.deletingPathExtension().lastPathComponent,
                                  project: Self.project(tail.cwd), title: tail.title, activity: tail.activity,
                                  excerpt: tail.excerpt, updated: updated, status: tail.status(at: now))
        }
    }

    private func antigravity(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let roots = environment["ANTIGRAVITY_DATA_DIR"]?.isEmpty == false
            ? [directory("ANTIGRAVITY_DATA_DIR", fallback: ".gemini/antigravity")]
            : [".gemini/antigravity", ".gemini/antigravity-cli", ".config/antigravity"].map { home.appending(path: $0) }
        let paths = Set(roots.map { root in
            let base = root.lastPathComponent == "conversations" ? root.deletingLastPathComponent() : root
            return base.appending(path: "conversation_summaries.db")
        })
        var previews: [SessionPreview] = []
        for file in paths {
            guard let db = PreviewDatabase(file) else { continue }
            previews += try db.rows("""
                SELECT conversation_id, substr(title, 1, 200), substr(preview, 1, 300),
                    last_modified_time, workspace_uris, status, not_fully_idle
                FROM conversation_summaries WHERE COALESCE(killed, 0) = 0 AND COALESCE(nesting_depth, 0) = 0
                ORDER BY last_modified_time DESC LIMIT 12
                """) { row in
                    guard let key = row.text(0), let updated = Self.date(row.text(3)), updated >= cutoff else { return nil }
                    let title = Self.preview(row.text(1), limit: 90)
                    let excerpt = Self.preview(row.text(2))
                    let uris = row.text(4).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }
                    let project = uris?.first.flatMap(URL.init(string:))?.lastPathComponent
                    let fresh = now.timeIntervalSince(updated) < 300
                    let status: SessionStatus = fresh && row.text(5) == "CASCADE_RUN_STATUS_RUNNING" ? .running
                        : fresh && row.number(6) > 0 ? .updating : .recent
                    return SessionPreview(provider: .antigravity, key: key, project: project, title: title, activity: nil,
                                          excerpt: excerpt == title ? nil : excerpt, updated: updated, status: status)
                } ?? []
        }
        return previews
    }

    private func opencode(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("OPENCODE_DATA_DIR", fallback: ".local/share/opencode")
        let dbFile = root.appending(path: "opencode.db")
        guard let db = PreviewDatabase(dbFile) else { return [] }
        let columns = db.columns("session_v2")
        guard ["id", "directory", "title", "time_updated"].allSatisfy(columns.contains) else { return [] }
        let busyExpr = columns.contains("time_busy") ? "COALESCE(time_busy, 0)" : "0"
        let idleExpr = columns.contains("time_idle") ? "COALESCE(time_idle, 0)" : "0"
        let parentFilter = columns.contains("parent_id") ? "AND parent_id IS NULL" : ""
        let archivedFilter = columns.contains("time_archived") ? "AND time_archived IS NULL" : ""
        return try db.rows("""
            SELECT id, directory, substr(COALESCE(title, ''), 1, 200), time_updated, \(busyExpr), \(idleExpr)
            FROM session_v2
            WHERE time_updated >= \(Self.milliseconds(cutoff)) \(parentFilter) \(archivedFilter)
            ORDER BY time_updated DESC LIMIT 12
            """) { row in
                guard let key = row.text(0), let updated = row.date(3), updated >= cutoff else { return nil }
                let busy = row.number(4)
                let idle = row.number(5)
                let fresh = now.timeIntervalSince(updated) < 300
                let status: SessionStatus = fresh && busy > idle ? .running : .recent
                return SessionPreview(provider: .opencode, key: key,
                                      project: Self.project(row.text(1)),
                                      title: Self.preview(row.text(2), limit: 90),
                                      activity: status == .running ? "Working" : nil,
                                      excerpt: nil, updated: updated, status: status)
            } ?? []
    }

    private func gemini(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("GEMINI_DATA_DIR", fallback: ".gemini/tmp")
        var candidates: [(URL, Date)] = []
        for project in files(root, matching: { _ in true }) {
            try Task.checkCancellation()
            let chats = project.appending(path: "chats")
            for file in files(chats, matching: { $0.pathExtension == "json" || $0.pathExtension == "jsonl" }) {
                guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true,
                      let modified = info.contentModificationDate, modified >= cutoff else { continue }
                candidates.append((file, modified))
            }
        }
        return candidates.sorted { $0.1 > $1.1 }.prefix(12).compactMap { file, modified in
            guard let summary = readJSONSession(file, fallbackDate: modified) else { return nil }
            let fresh = now.timeIntervalSince(summary.updated) < 120
            let status: SessionStatus = fresh && summary.unfinished ? .updating : .recent
            return SessionPreview(provider: .gemini, key: file.deletingPathExtension().lastPathComponent,
                                  project: Self.project(summary.cwd), title: summary.title,
                                  activity: summary.activity, excerpt: summary.excerpt,
                                  updated: summary.updated, status: status)
        }
    }

    private func copilot(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("COPILOT_HOME", fallback: ".copilot").appending(path: "session-state")
        var candidates: [(URL, Date)] = []
        for file in files(root, matching: { $0.pathExtension == "json" || $0.pathExtension == "jsonl" }) {
            try Task.checkCancellation()
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let modified = info.contentModificationDate, modified >= cutoff else { continue }
            candidates.append((file, modified))
        }
        return candidates.sorted { $0.1 > $1.1 }.prefix(12).compactMap { file, modified in
            guard let summary = readJSONSession(file, fallbackDate: modified) else { return nil }
            let fresh = now.timeIntervalSince(summary.updated) < 120
            let status: SessionStatus = fresh && summary.unfinished ? .updating : .recent
            return SessionPreview(provider: .copilot, key: file.deletingPathExtension().lastPathComponent,
                                  project: Self.project(summary.cwd), title: summary.title,
                                  activity: summary.activity, excerpt: summary.excerpt,
                                  updated: summary.updated, status: status)
        }
    }

    private func amp(cutoff: Date, now: Date) throws -> [SessionPreview] {
        let root = directory("AMP_DATA_DIR", fallback: ".local/share/amp").appending(path: "threads")
        var candidates: [(URL, Date)] = []
        for file in files(root, matching: { $0.pathExtension == "json" || $0.pathExtension == "jsonl" }) {
            try Task.checkCancellation()
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let modified = info.contentModificationDate, modified >= cutoff else { continue }
            candidates.append((file, modified))
        }
        return candidates.sorted { $0.1 > $1.1 }.prefix(12).compactMap { file, modified in
            guard let summary = readJSONSession(file, fallbackDate: modified) else { return nil }
            let fresh = now.timeIntervalSince(summary.updated) < 120
            let status: SessionStatus = fresh && summary.unfinished ? .updating : .recent
            return SessionPreview(provider: .amp, key: file.deletingPathExtension().lastPathComponent,
                                  project: Self.project(summary.cwd), title: summary.title,
                                  activity: summary.activity, excerpt: summary.excerpt,
                                  updated: summary.updated, status: status)
        }
    }

    private struct JSONSessionSummary {
        var cwd: String?
        var title: String?
        var activity: String?
        var excerpt: String?
        var updated: Date
        var unfinished = false
    }

    /// Reads bounded JSON or JSONL session transcripts (at most 256 KiB) without
    /// surfacing reasoning blocks or tool inputs.
    private func readJSONSession(_ file: URL, fallbackDate: Date) -> JSONSessionSummary? {
        let limit = 256 * 1024
        guard let info = try? file.resourceValues(forKeys: [.fileSizeKey]),
              let size = info.fileSize, size > 0,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let start = file.pathExtension == "jsonl" ? max(0, size - limit) : 0
        if start > 0 { try? handle.seek(toOffset: UInt64(start)) }
        guard let data = try? handle.read(upToCount: limit), !data.isEmpty else { return nil }

        var summary = JSONSessionSummary(updated: fallbackDate)
        func extractText(_ value: Any?) -> String? {
            if let str = value as? String { return Self.preview(str) }
            if let parts = value as? [[String: Any]] {
                for part in parts.reversed() {
                    let kind = (part["type"] as? String ?? "").lowercased()
                    if kind == "thinking" || kind == "reasoning" || kind.contains("tool") { continue }
                    if let text = part["text"] as? String, let clean = Self.preview(text) { return clean }
                }
            }
            return nil
        }

        if file.pathExtension == "json",
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            summary.cwd = (obj["cwd"] ?? obj["workspace"] ?? obj["projectDir"]) as? String
            summary.title = Self.preview((obj["title"] ?? obj["summary"]) as? String, limit: 90)
            if let ts = Self.date((obj["lastUpdated"] ?? obj["updatedAt"] ?? obj["updated_at"]) as? String) {
                summary.updated = ts
            }
            if let messages = obj["messages"] as? [[String: Any]] {
                for msg in messages.reversed() {
                    let role = ((msg["role"] ?? msg["type"]) as? String ?? "").lowercased()
                    if role == "assistant" || role == "model" || role == "gemini" {
                        if let text = extractText(msg["content"] ?? msg["parts"] ?? msg["text"]) {
                            summary.excerpt = text
                            summary.activity = "Replied"
                            break
                        }
                    }
                }
            }
            return summary.title != nil || summary.excerpt != nil || summary.cwd != nil ? summary : nil
        }

        let lines = data.split(separator: 10, omittingEmptySubsequences: false)
        for line in start > 0 ? lines.dropFirst() : lines[...] {
            guard !line.isEmpty, let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            if let cwd = (obj["cwd"] ?? obj["workspace"]) as? String { summary.cwd = cwd }
            if let title = (obj["title"] ?? obj["summary"]) as? String { summary.title = Self.preview(title, limit: 90) }
            if let ts = Self.date((obj["timestamp"] ?? obj["updatedAt"] ?? obj["updated_at"]) as? String) {
                summary.updated = max(summary.updated, ts)
            }
            let role = ((obj["role"] ?? obj["type"]) as? String ?? "").lowercased()
            if role == "assistant" || role == "model" || role == "gemini" {
                let message = (obj["message"] as? [String: Any]) ?? obj
                if let text = extractText(message["content"] ?? message["parts"] ?? message["text"]) {
                    summary.excerpt = text
                    summary.activity = "Replied"
                    summary.unfinished = false
                }
            } else if role == "user" {
                summary.unfinished = true
                summary.activity = "Started a turn"
            }
        }
        return summary.title != nil || summary.excerpt != nil || summary.cwd != nil ? summary : nil
    }

    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let timestamp = value.replacingOccurrences(of: " ", with: "T")
        return (try? Date(timestamp, strategy: .iso8601.time(includingFractionalSeconds: true)))
            ?? (try? Date(timestamp, strategy: .iso8601))
    }

    static func project(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    static func preview(_ text: String?, limit: Int = 180) -> String? {
        guard let text else { return nil }
        let snippet = text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !snippet.isEmpty else { return nil }
        return snippet.count > limit ? String(snippet.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : snippet
    }

    static func toolLabel(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        return switch name.lowercased() {
        case "bash", "shell", "exec_command": "Terminal command"
        case "read", "read_file": "Read file"
        case "edit", "write", "apply_patch", "multiedit": "Edit files"
        case "grep", "glob", "search", "search_query": "Search"
        default: "Tool · \(String(name.prefix(45)))"
        }
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }
}

private struct PreviewRow {
    let statement: OpaquePointer

    func text(_ index: Int32) -> String? {
        sqlite3_column_text(statement, index).map { String(cString: $0) }
    }

    func number(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
    func date(_ index: Int32) -> Date? {
        let value = number(index)
        guard value > 0 else { return nil }
        return Date(timeIntervalSince1970: value / 1000)
    }
}

/// A short read-only connection for session summary queries.
private final class PreviewDatabase {
    let handle: OpaquePointer

    init?(_ file: URL) {
        let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info?.isRegularFile == true, info?.isSymbolicLink != true else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        handle = db
        sqlite3_busy_timeout(handle, 100)
        sqlite3_exec(handle, "PRAGMA trusted_schema = OFF", nil, nil, nil)
    }

    deinit { sqlite3_close(handle) }

    func columns(_ table: String) -> Set<String> {
        Set((try? rows("PRAGMA table_info(\(table))") { $0.text(1) }) ?? [])
    }

    func rows<Value>(_ query: String, decode: (PreviewRow) throws -> Value?) throws -> [Value]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        var result: [Value] = []
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let value = try decode(PreviewRow(statement: statement)) { result.append(value) }
            case SQLITE_DONE: return result
            default: return nil
            }
        }
    }
}
