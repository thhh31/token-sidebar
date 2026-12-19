import Foundation
import SQLite3

final class Database {
    private let db: OpaquePointer
    init(_ url: URL) throws {
        var connection: OpaquePointer?
        guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let connection else {
            sqlite3_close(connection)
            throw ReadIssue.unreadable
        }
        db = connection
        sqlite3_busy_timeout(db, 250)
        try query("PRAGMA trusted_schema = OFF") { _ in }
        try query("BEGIN") { _ in }
    }
    deinit { sqlite3_close(db) }

    func query(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ReadIssue.unsupported
        }
        defer { sqlite3_finalize(statement) }
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return
            case SQLITE_ROW: try body(statement)
            default: throw ReadIssue.unreadable
            }
        }
    }

    func tables() throws -> Set<String> {
        var result = Set<String>()
        try query("SELECT name FROM sqlite_master WHERE type='table'") {
            result.insert(String(cString: sqlite3_column_text($0, 0)))
        }
        return result
    }
}
