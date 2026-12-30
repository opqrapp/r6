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
    let total = rowCount(database)
    let query = prepare(database, "SELECT prefix,body FROM pages WHERE id=?")
    defer { checked(sqlite3_finalize(query)) }
    print("model,rows,page,load_ns,split_ns,step,ms,rss_bytes,peak_rss_bytes,footprint_bytes")
    let count = total / 256
    for i in 0..<1003 {
        let page: Int
        switch i {
        case 1000: page = 0
        case 1001: page = count / 2
        case 1002: page = count - 1
        default: page = (i * 104729) % count
        }
        try autoreleasepool {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let outline = try readPage(query, page)
            let loaded = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let (split, focus) = try outline.editing(.split, 0...0, outline.rows[0].text + "\n")!
            let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            precondition(split.rows.count == 257 && split.rows[1].id == focus && split.rows[1].text.isEmpty)
            precondition(outline.rows.count == 256 && outline.rows.start(255) == 255 * 41)
            for k in [0, 255] {
                let row = split.rows[k == 0 ? 0 : 256]
                let globalID = page * 256 + k + 1
                precondition(row.id == UInt64(k + 1) && row.text.utf16.count == 40)
                precondition(row.text.hasSuffix(String(format: "%010d", globalID - 1)))
            }
            withExtendedLifetime((outline, split)) {
                report_model("swift-pages", UInt64(total), UInt64(page), loaded - start, end - loaded,
                             "load+split", end - start)
            }
        }
    }
}

var db: OpaquePointer?
checked(sqlite3_open_v2(CommandLine.arguments[1], &db, SQLITE_OPEN_READONLY, nil))
try probe(db!)
checked(sqlite3_close(db))
