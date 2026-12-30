// Read-only comparison adapter. 69264ddd does not natively open paged files.
import Foundation
import SQLite3

func checked(_ status: Int32) {
    precondition(status == SQLITE_OK, "SQLite error \(status)")
}

func prepare(_ db: OpaquePointer, _ query: String) -> OpaquePointer {
    var statement: OpaquePointer?
    checked(sqlite3_prepare_v2(db, query, -1, &statement, nil))
    return statement!
}

func rowCount(_ db: OpaquePointer) -> Int {
    let statement = prepare(db, "SELECT total FROM manifest")
    defer { checked(sqlite3_finalize(statement)) }
    precondition(sqlite3_step(statement) == SQLITE_ROW, "Incomplete fixture")
    let total = Int(sqlite3_column_int64(statement, 0))
    precondition((256...1_000_000_000).contains(total) && total % 256 == 0)
    precondition(sqlite3_step(statement) == SQLITE_DONE)
    return total
}

@MainActor
func readPage(_ query: OpaquePointer, _ page: Int) throws -> Outline {
    checked(sqlite3_bind_int64(query, 1, Int64(page)))
    precondition(sqlite3_step(query) == SQLITE_ROW)
    let prefix = String(cString: sqlite3_column_text(query, 0))
    let body = String(cString: sqlite3_column_text(query, 1))
    checked(sqlite3_reset(query))
    // Outline(preorder:) requires IDs 1...256. Global ID is page * 256 + local ID.
    let suffixes = body.utf8.split(separator: 10, omittingEmptySubsequences: false)
    precondition(prefix.utf16.count == 30 && suffixes.count == 256)
    let rows = suffixes.enumerated().map { i, suffix in
        Row(id: UInt64(i + 1), depth: 0, text: prefix + String(decoding: suffix, as: UTF8.self))
    }
    return try Outline(preorder: rows)
}

@MainActor
func probe(_ database: OpaquePointer) throws {
    let total = UInt64(rowCount(database))
    let query = prepare(database, "SELECT prefix,body FROM pages WHERE id=?")
    defer { checked(sqlite3_finalize(query)) }
    start_csv()
    for i in 0..<1003 {
        let page = seek_page(total, UInt64(i))
        try autoreleasepool {
            let start = tick()
            let outline = try readPage(query, Int(page))
            let loaded = tick()
            let (edited, focus) = try outline.editing(.split, 0...0, outline.rows[0].text + "\n")!
            let split = tick()
            var text = ""
            for row in edited.rows {
                if !text.isEmpty { text.append("\n") }
                text.append(row.text)
            }
            let data = Data(text.utf8)
            let end = tick()
            precondition(edited.rows.count == 257 && edited.rows[1].id == focus && edited.rows[1].text.isEmpty)
            precondition(outline.rows.count == 256 && outline.rows.start(255) == 255 * 41)
            withExtendedLifetime((outline, edited)) {
                data.withUnsafeBytes { bytes in
                    report_page("swift", total, page, loaded - start, split - loaded, end - split,
                                bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count)
                }
            }
        }
    }
}

var db: OpaquePointer?
checked(sqlite3_open_v2(CommandLine.arguments[1], &db, SQLITE_OPEN_READONLY, nil))
try probe(db!)
checked(sqlite3_close(db))
