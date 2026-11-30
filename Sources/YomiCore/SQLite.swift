import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thin wrapper over one SQLite connection. Not thread-safe; DictionaryStore serializes access.
final class SQLiteDB {
    let handle: OpaquePointer

    init(path: String) throws {
        var h: OpaquePointer?
        guard sqlite3_open_v2(path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let h else {
            let message = h.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(h)
            throw YomiError("sqlite: \(message) (\(path))")
        }
        handle = h
        sqlite3_busy_timeout(h, 5000)
    }

    deinit { sqlite3_close_v2(handle) }

    var lastError: YomiError { YomiError("sqlite: \(String(cString: sqlite3_errmsg(handle)))") }
    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError }
    }

    func prepare(_ sql: String) throws -> Statement {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw lastError }
        return Statement(stmt, db: self)
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}

final class Statement {
    private let stmt: OpaquePointer
    private let db: SQLiteDB

    fileprivate init(_ stmt: OpaquePointer, db: SQLiteDB) {
        self.stmt = stmt
        self.db = db
    }

    deinit { sqlite3_finalize(stmt) }

    func bind(_ i: Int32, _ value: String) { sqlite3_bind_text(stmt, i, value, -1, transient) }
    func bind(_ i: Int32, _ value: Int64) { sqlite3_bind_int64(stmt, i, value) }
    func bind(_ i: Int32, _ value: String?) {
        if let value { bind(i, value) } else { sqlite3_bind_null(stmt, i) }
    }

    /// Steps once. True while a row is available.
    func step() throws -> Bool {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw db.lastError
        }
    }

    /// Runs a statement that returns no rows, then resets it for reuse.
    func run() throws {
        defer { sqlite3_reset(stmt) }
        _ = try step()
    }

    func reset() { sqlite3_reset(stmt) }

    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
    func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
}
