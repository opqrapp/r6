import Foundation

@MainActor
func timed<T>(_ name: String, _ run: () throws -> T) rethrows -> T {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try run()
    let nanoseconds = DispatchTime.now().uptimeNanoseconds - start
    print(name, Double(nanoseconds) / 1_000_000)
    return result
}

@MainActor
func runBenchmark() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? files.removeItem(at: url) }

    let body = String(repeating: "다음 회의 준비", count: 5)
    precondition(body.utf16.count == 40)
    var rows = (0..<1_000_000).map { _ in WorkspaceRow(depth: 0, content: [.init(type: .text, text: body)]) }
    let doc = try timed("create") {
        try store.create(.document, name: "회의록", parent: nil, rows: rows)
    }
    for _ in 0..<4 {
        try autoreleasepool {
            let snapshot = try timed("read") { try store.load(doc.id) }
            precondition(snapshot.rows.count == 1_000_000 && snapshot.rows.last?.content.first?.text == body)
        }
    }
    var revision = doc.revision
    for i in 0..<4 {
        var first = rows[0]
        first.content = [.init(type: .text, text: i.isMultiple(of: 2) ? body + "가" : body)]
        let patch = [first]
        let next = try timed("partial") { try store.saveContent(doc.id, revision: revision, rows: patch) }
        precondition(next == revision + 1)
        revision = next
    }
    for i in 0..<4 {
        if i.isMultiple(of: 2) {
            rows.insert(WorkspaceStore.blankRow(), at: 1)
        } else {
            rows.remove(at: 1)
        }
        let next = try timed("full") { try store.save(doc.id, revision: revision, rows: rows) }
        precondition(next == revision + 1)
        revision = next
    }
    let saved = try store.load(doc.id)
    precondition(saved.rows == rows && saved.revision == 9)
    try store.db.transaction {
        for i in 1...2_000 {
            try store.db.run("INSERT INTO entries(id,name,kind,revision) VALUES(?,?,'folder',0)",
                             [UUID().uuidString, "폴더 \(i)"])
        }
    }
    for _ in 0..<4 {
        try autoreleasepool {
            let entries = try timed("list") { try store.entries() }
            precondition(entries.count == 2_001)
        }
    }
    for i in 0..<4 {
        if i == 0 { var info = rusage(); precondition(getrusage(RUSAGE_SELF, &info) == 0); print("peak", info.ru_maxrss) }
        let region: WorkspaceEdits.Region
        if i.isMultiple(of: 2) {
            rows.insert(WorkspaceStore.blankRow(), at: 1)
            region = .init(current: 1..<2, original: [])
        } else {
            let old = rows.remove(at: 1)
            region = .init(current: 1..<1, original: [.init(id: old.id, depth: old.depth)])
        }
        guard let delta = WorkspaceSplice(regions: [region], content: IndexSet(), count: rows.count,
                                          identity: { .init(id: rows[$0].id, depth: rows[$0].depth) },
                                          row: { rows[$0] }) else { preconditionFailure("missing splice") }
        let next = try timed("splice") { try store.save(doc.id, revision: revision, splice: delta) }
        precondition(next == revision + 1)
        revision = next
    }
    let final = try store.load(doc.id)
    precondition(final.rows == rows && final.revision == 13)
}

try runBenchmark()
