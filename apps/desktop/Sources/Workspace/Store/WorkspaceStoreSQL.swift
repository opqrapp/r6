import Foundation
import SQLite3

enum WorkspaceStoreError: LocalizedError {
    case conflict, corrupt, invalidEntry, invalidRows, missingAsset
    case sqlite(String)

    var errorDescription: String? {
        switch self {
        case .conflict: "다른 곳에서 문서가 변경되었습니다. 편집 중인 내용을 따로 보관해 주세요."
        case .corrupt: "워크스페이스 형식이나 저장된 데이터가 올바르지 않습니다."
        case .invalidEntry: "이름이 겹치거나 사용할 수 없는 이름 또는 폴더입니다."
        case .invalidRows: "행의 순서, 소속 또는 내용이 올바르지 않습니다."
        case .missingAsset: "첨부 원본을 찾을 수 없거나 원본 파일이 변경되었습니다."
        case .sqlite(let message): "워크스페이스를 읽거나 쓸 수 없습니다. \(message)"
        }
    }
}

// Every bound value is text or NULL. STRICT tables convert decimal values to integers.
final class WorkspaceSQL {
    private let handle: OpaquePointer
    var beforeCommit: (@Sendable () throws -> Void)?

    init(url: URL, create: Bool, readOnly: Bool = false) throws {
        try AppStorage.rejectLinks(url)
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOFOLLOW | (create ? SQLITE_OPEN_CREATE : 0)
        let result = sqlite3_open_v2(url.path, &db, flags, nil)
        guard result == SQLITE_OK, let db else {
            defer { sqlite3_close(db) }
            throw WorkspaceStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        handle = db
        if readOnly { sqlite3_busy_timeout(db, 500) }
        try execute("PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF;")
    }

    deinit { sqlite3_close(handle) }

    private var failure: WorkspaceStoreError {
        .sqlite(String(cString: sqlite3_errmsg(handle)))
    }

    func transaction<T>(write: Bool = true, _ body: () throws -> T) throws -> T {
        try execute(write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body()
            if write { try beforeCommit?() }
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    // Only constant schema and transaction statements go through sqlite3_exec.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    struct Record {
        fileprivate let statement: OpaquePointer

        func optional(_ column: Int32) throws -> String? {
            if sqlite3_column_type(statement, column) == SQLITE_NULL { return nil }
            return try string(column)
        }

        func string(_ column: Int32) throws -> String {
            guard sqlite3_column_type(statement, column) == SQLITE_TEXT,
                  let buffer = sqlite3_column_text(statement, column) else { throw WorkspaceStoreError.corrupt }
            let bytes = UnsafeBufferPointer(start: buffer, count: Int(sqlite3_column_bytes(statement, column)))
            guard let text = String(validating: bytes, as: UTF8.self), !text.utf8.contains(0) else {
                throw WorkspaceStoreError.corrupt
            }
            return text
        }

        func number(_ column: Int32) throws -> Int64 {
            guard sqlite3_column_type(statement, column) == SQLITE_INTEGER else { throw WorkspaceStoreError.corrupt }
            return sqlite3_column_int64(statement, column)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        return statement
    }

    private func bind(_ values: [String?], to statement: OpaquePointer) throws {
        precondition(values.count == sqlite3_bind_parameter_count(statement))
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            // SQLite's -1 length treats the first NUL as the end of the value.
            guard value?.utf8.contains(0) != true else { throw WorkspaceStoreError.corrupt }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, index, value, -1, transient) == SQLITE_OK else { throw failure }
        }
    }

    // Reuse within a batch. bind replaces every parameter, including NULLs, after reset.
    final class Update {
        private let db: WorkspaceSQL
        private let statement: OpaquePointer

        init(_ db: WorkspaceSQL, _ sql: String) throws {
            self.db = db
            statement = try db.prepare(sql)
        }

        deinit { sqlite3_finalize(statement) }

        func run(_ values: [String?]) throws {
            try db.bind(values, to: statement)
            guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_reset(statement) == SQLITE_OK else {
                throw db.failure
            }
        }
    }

    func query<T>(_ sql: String, _ values: [String?] = [], _ transform: (Record) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        try bind(values, to: statement)
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try transform(Record(statement: statement)))
            case SQLITE_DONE: return rows
            default: throw failure
            }
        }
    }

    func run(_ sql: String, _ values: [String?]) throws {
        let _: [Void] = try query(sql, values) { _ in throw WorkspaceStoreError.corrupt }
    }

    var changedCount: Int64 { sqlite3_changes64(handle) }
    func changed() -> Bool { changedCount > 0 }

    func one<T>(_ sql: String, _ values: [String?] = [], _ transform: (Record) throws -> T) throws -> T {
        let rows = try query(sql, values, transform)
        guard rows.count == 1, let row = rows.first else { throw WorkspaceStoreError.corrupt }
        return row
    }
}
