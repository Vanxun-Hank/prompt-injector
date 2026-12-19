import CSQLite
import Foundation

/// Owned by one CompanionStore actor. Never suspend inside a transaction.
final class CompanionSQLite {
    struct Row {
        fileprivate let statement: OpaquePointer
        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
        func string(_ column: Int32) -> String {
            guard let bytes = sqlite3_column_text(statement, column) else { return "" }
            return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
        }
    }

    private let handle: OpaquePointer
    private let log: DiagnosticLog?

    init(url: URL, log: DiagnosticLog?) throws {
        self.log = log
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            if let db { sqlite3_close_v2(db) }
            throw SQLiteFailure(code: rc)
        }
        handle = db
        sqlite3_busy_timeout(db, 1500)
        try execute("PRAGMA foreign_keys=ON")
    }

    deinit { sqlite3_close_v2(handle) }

    func transaction<T>(_ stage: String, _ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            log?.write(.storageSaved, fields: .init(stage: stage))
            return value
        } catch {
            try? execute("ROLLBACK")
            log?.write(.storageFailed, level: .warning, fields: .init(stage: stage, systemCode: (error as? SQLiteFailure).map { Int($0.code) }))
            throw error
        }
    }

    var changes: Int { Int(sqlite3_changes(handle)) }

    func execute(_ sql: String, _ parameters: [String] = []) throws {
        _ = try rows(sql, parameters) { _ in () }
    }

    func scalar(_ sql: String, _ parameters: [String] = []) throws -> Int {
        try rows(sql, parameters) { $0.int(0) }.first ?? 0
    }

    func rows<T>(_ sql: String, _ parameters: [String] = [], _ decode: (Row) throws -> T) throws -> [T] {
        var prepared: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
        guard rc == SQLITE_OK, let prepared else { throw SQLiteFailure(code: rc) }
        defer { sqlite3_finalize(prepared) }
        guard sqlite3_bind_parameter_count(prepared) == parameters.count else { throw SQLiteFailure(code: SQLITE_RANGE) }
        for (index, value) in parameters.enumerated() {
            guard let size = Int32(exactly: value.utf8.count) else { throw SQLiteFailure(code: SQLITE_TOOBIG) }
            let rc = sqlite3_bind_text(prepared, Int32(index + 1), value, size, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard rc == SQLITE_OK else { throw SQLiteFailure(code: rc) }
        }
        var result = [T]()
        while true {
            switch sqlite3_step(prepared) {
            case SQLITE_ROW: result.append(try decode(Row(statement: prepared)))
            case SQLITE_DONE: return result
            default: throw SQLiteFailure(code: sqlite3_errcode(handle))
            }
        }
    }
}
