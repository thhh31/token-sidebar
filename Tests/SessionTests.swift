import Foundation
import SQLite3
import Testing
@testable import TokenSidebar

@Test func sessionStatusPreviewsAndSelection() throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let timestamp = start.ISO8601Format()
    let codex = """
    discarded first line
    {"type":"event_msg","timestamp":"\(timestamp)","payload":{"type":"task_started"}}
    {"type":"response_item","timestamp":"\(timestamp)","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"I’m checking the build."}]}}
    {"type":"response_item","timestamp":"\(timestamp)","payload":{"type":"custom_tool_call","name":"exec_command","input":"PRIVATE"}}
    {"type":"response_item","payload":
    """
    let active = try TailActivity.parse(Data(codex.utf8), provider: .codex, startsMidFile: true)
    #expect(active.status(at: start) == .running && active.status(at: start.addingTimeInterval(400)) == .recent)
    #expect(active.activity == "Terminal command" && active.excerpt == "I’m checking the build.")
    let done = try TailActivity.parse(Data((codex + "\n" + """
    {"type":"event_msg","timestamp":"\(timestamp)","payload":{"type":"task_complete"}}
    """).utf8), provider: .codex, startsMidFile: true)
    #expect(done.status(at: start) == .recent && done.activity == "Turn completed")

    let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let claude = home.appending(path: ".claude/projects/example")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
    let transcript = claude.appending(path: "session.jsonl")
    try Data("""
    {"type":"user","timestamp":"\(timestamp)","cwd":"/code/example","message":{"content":"PRIVATE prompt"}}
    {"type":"assistant","timestamp":"\(timestamp)","cwd":"/code/example","message":{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"PRIVATE reasoning"},{"type":"text","text":"I’m reading the project."},{"type":"tool_use","name":"Read","input":{"path":"PRIVATE"}}]}}
    """.utf8).write(to: transcript)
    try FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: transcript.path)

    let antigravity = home.appending(path: ".gemini/antigravity")
    try FileManager.default.createDirectory(at: antigravity, withIntermediateDirectories: true)
    let path = antigravity.appending(path: "conversation_summaries.db").path
    var db: OpaquePointer?
    guard sqlite3_open(path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
    defer { sqlite3_close(db) }
    let sqlDate = timestamp.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: ".123456+00:00")
    guard sqlite3_exec(db, """
        CREATE TABLE conversation_summaries (conversation_id TEXT, title TEXT, preview TEXT, last_modified_time TEXT,
            workspace_uris TEXT, status TEXT, not_fully_idle INT, killed INT, nesting_depth INT);
        INSERT INTO conversation_summaries VALUES ('agy', 'Build preview', 'Bundling the app', '\(sqlDate)',
            '["file:///tmp/sample"]', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, 0);
        """, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }

    let history = SessionHistory(home: home, environment: [:])
    let rows = try history.read(providers: [.claude, .antigravity], now: start.addingTimeInterval(1))
    #expect(rows.map(\.provider) == [.antigravity, .claude])
    #expect(rows.map(\.status) == [.running, .updating])
    #expect(rows.map(\.project) == ["sample", "example"])
    #expect(rows.last?.excerpt == "I’m reading the project." && rows.last?.activity == "Read file")
    let filtered = try history.read(providers: [.claude], now: start.addingTimeInterval(1))
    #expect(filtered.map(\.provider) == [.claude])
}

private func createDatabase(_ url: URL, sql: String) throws {
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
}

@Test func codexReadsOnlyLocalSessionTranscripts() throws {
    let fm = FileManager.default
    let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let root = home.appending(path: "custom")
    let sessions = root.appending(path: "sessions")
    let external = root.appending(path: "sessions-other")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    try fm.createDirectory(at: external, withIntermediateDirectories: true)
    let link = sessions.appending(path: "linked")
    try fm.createSymbolicLink(at: link, withDestinationURL: external)

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let event = """
    {"type":"response_item","timestamp":"\(now.ISO8601Format())","payload":{"type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Local preview"}]}}
    """
    for folder in [sessions, external] {
        try Data(event.utf8).write(to: folder.appending(path: "log.jsonl"))
    }

    let path = root.path.replacingOccurrences(of: "'", with: "''")
    try createDatabase(root.appending(path: "state_5.sqlite"), sql: """
        CREATE TABLE threads (id TEXT, cwd TEXT, title TEXT, updated_at INTEGER, archived INTEGER, rollout_path TEXT, source TEXT);
        INSERT INTO threads VALUES
            ('a', '/tmp/app', 'Local', 1800000000, 0, '\(path)/sessions/log.jsonl', 'cli'),
            ('b', '/tmp/app', 'External', 1800000000, 0, '\(path)/sessions-other/log.jsonl', 'cli'),
            ('c', '/tmp/app', 'Linked', 1800000000, 0, '\(path)/sessions/linked/log.jsonl', 'cli'),
            ('d', '/tmp/app', 'Archived', 1800000000, 1, '\(path)/sessions/log.jsonl', 'cli'),
            ('e', '/tmp/app', 'Nested', 1800000000, 0, '\(path)/sessions/log.jsonl', 'subagent');
        """)
    let history = SessionHistory(home: home, environment: ["CODEX_HOME": root.path])
    let rows = try history.read(providers: [.codex], now: now)
    #expect(rows.map(\.key) == ["a", "b", "c"])
    #expect(rows.compactMap(\.excerpt) == ["Local preview"])
    #expect(rows.first?.activity == "Replied")
}

@Test func additionalProviderSessionReaders() throws {
    let fm = FileManager.default
    let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let ts = now.ISO8601Format()

    // OpenCode SQLite session_v2
    let ocDir = home.appending(path: ".local/share/opencode")
    try fm.createDirectory(at: ocDir, withIntermediateDirectories: true)
    let ms = Int64(now.timeIntervalSince1970 * 1000)
    try createDatabase(ocDir.appending(path: "opencode.db"), sql: """
        CREATE TABLE session_v2 (id TEXT, parent_id TEXT, directory TEXT, title TEXT, time_updated INTEGER, time_busy INTEGER, time_idle INTEGER, time_archived INTEGER);
        INSERT INTO session_v2 VALUES
            ('s1', NULL, '/code/widget', 'Refactor bezel', \(ms), \(ms), \(ms - 5000), NULL),
            ('s2', 's1', '/code/widget', 'Subagent task', \(ms), NULL, NULL, NULL),
            ('s3', NULL, '/code/widget', 'Archived task', \(ms), NULL, NULL, \(ms));
        """)

    // Gemini CLI JSON chat
    let gemDir = home.appending(path: ".gemini/tmp/abc123/chats")
    try fm.createDirectory(at: gemDir, withIntermediateDirectories: true)
    let gemFile = gemDir.appending(path: "session-1.json")
    try Data("""
        {"cwd":"/code/demo","title":"Fix build","lastUpdated":"\(ts)","messages":[{"role":"model","parts":[{"type":"thinking","text":"PRIVATE"},{"type":"text","text":"Updated Package.swift"}]}]}
        """.utf8).write(to: gemFile)
    try fm.setAttributes([.modificationDate: now], ofItemAtPath: gemFile.path)

    // Copilot JSONL session
    let copDir = home.appending(path: ".copilot/session-state")
    try fm.createDirectory(at: copDir, withIntermediateDirectories: true)
    let copFile = copDir.appending(path: "sess.jsonl")
    try Data("""
        {"type":"assistant","timestamp":"\(ts)","cwd":"/code/api","title":"Add tests","content":"All unit tests pass."}
        """.utf8).write(to: copFile)
    try fm.setAttributes([.modificationDate: now], ofItemAtPath: copFile.path)

    // Amp JSON thread
    let ampDir = home.appending(path: ".local/share/amp/threads")
    try fm.createDirectory(at: ampDir, withIntermediateDirectories: true)
    let ampFile = ampDir.appending(path: "T-1.json")
    try Data("""
        {"cwd":"/code/web","title":"Audit CSS","updatedAt":"\(ts)","messages":[{"role":"assistant","content":"Cleaned up layout rules."}]}
        """.utf8).write(to: ampFile)
    try fm.setAttributes([.modificationDate: now], ofItemAtPath: ampFile.path)

    let history = SessionHistory(home: home, environment: [:])
    let rows = try history.read(providers: [.opencode, .gemini, .copilot, .amp, .custom], now: now.addingTimeInterval(10))
    #expect(rows.count == 4)
    #expect(rows.first?.provider == .opencode && rows.first?.status == .running && rows.first?.project == "widget")
    #expect(rows.contains { $0.provider == .gemini && $0.excerpt == "Updated Package.swift" })
    #expect(rows.contains { $0.provider == .copilot && $0.project == "api" })
    #expect(rows.contains { $0.provider == .amp && $0.title == "Audit CSS" })
}
