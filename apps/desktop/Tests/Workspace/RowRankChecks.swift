import Foundation

@MainActor
func checkRowRanks() throws {
    precondition(RowRank.legacy(0) == "800000000000000008")
    for invalid in ["", "0", "a0", "A", "23g", "1\u{0}f", "가", String(repeating: "1", count: 513)] {
        precondition(!RowRank.valid(invalid))
    }
    for (left, right) in [("1", "11"), ("01", "010001"), ("a99f", "aa"), ("fe", "ff")] {
        let a = RowRank.keys(between: left, and: right, count: 32)!
        let b = RowRank.keys(between: left, and: right, count: 32)!
        precondition(a.last! < b[0] || b.last! < a[0])
        for run in [a, b] {
            precondition(left < run[0] && run.last! < right && run.allSatisfy(RowRank.valid))
            precondition(zip(run, run.dropFirst()).allSatisfy { $0 < $1 })
        }
    }
    var first = "8", last = "8"
    for _ in 0..<2_000 {
        let low = RowRank.keys(between: nil, and: first, count: 1)![0]
        let high = RowRank.keys(between: last, and: nil, count: 1)![0]
        precondition(low < first && high > last && low.count == 41 && high.count == 41)
        first = low
        last = high
    }
    let reordered = try WorkspaceStore.siblingRanks(["1", "8", "3", "6", "9"])
    precondition(reordered[0] == "1" && reordered[2...] == ["3", "6", "9"])
    precondition(reordered[1] > "1" && reordered[1] < "3")
    let tight = String(repeating: "1", count: 511)
    precondition(RowRank.keys(between: tight, and: tight + "1", count: 1) == nil)
    let reset = try WorkspaceStore.siblingRanks([tight, nil, tight + "1"])
    precondition(reset.count == 3 && reset[0] < reset[1] && reset[1] < reset[2])

    // A migrated workspace's old log must replay with the exact same sibling order.
    let id = UUID().uuidString
    let legacy = #"{"id":"\#(id)","content":[],"position":1}"#
    let row = try JSONDecoder().decode(SyncRow.self, from: Data(legacy.utf8))
    precondition(row.rank == RowRank.legacy(1))
    for fields in [#""position":-1"#, #""rank":"a0""#, #""rank":"a","position":1"#] {
        let wire = #"{"id":"\#(id)","content":[],\#(fields)}"#
        precondition((try? JSONDecoder().decode(SyncRow.self, from: Data(wire.utf8))) == nil)
    }
    try checkRankRebalance(tight)
    try checkLaterRankRebalance(tight)
    print("분수 순서 키, 양 끝 삽입, 정밀도 한계와 기존 이벤트 변환 통과")
}

@MainActor
private func checkRankRebalance(_ tight: String) throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let rows = [0, 1, 1, 0].map { WorkspaceRow(depth: $0, content: [.init(type: .text, text: "본문")]) }
    let doc = try store.create(.document, name: "형제", parent: nil, rows: rows)
    func roots() throws -> [String] {
        try store.db.query("SELECT rank FROM rows WHERE parent_id IS NULL ORDER BY rank") { try $0.string(0) }
    }
    let before = try roots()
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight, rows[1].id])
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight + "1", rows[2].id])
    var expanded = rows
    expanded.insert(WorkspaceRow(depth: 1, content: [.init(type: .text, text: "사이")]), at: 2)
    let splice = WorkspaceSplice(from: rows, to: expanded)!
    _ = try store.save(doc.id, revision: doc.revision, splice: splice)
    let after = try roots()
    let saved = try store.load(doc.id)
    precondition(after == before && saved.rows == expanded)
}

// If a later gap exhausts the rank budget, the full writer must still see the first deletion.
@MainActor
private func checkLaterRankRebalance(_ tight: String) throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let rows = [0, 1, 1, 0, 1, 1, 0].map { WorkspaceRow(depth: $0, content: [.init(type: .text, text: "본문")]) }
    let doc = try store.create(.document, name: "서로 다른 부모", parent: nil, rows: rows)
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight, rows[4].id])
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight + "1", rows[5].id])
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let seed = try store.pendingSync()!
    try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])

    var edited = rows
    let added = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "사이")])
    edited.insert(added, at: 5)
    edited.remove(at: 1)
    edited[6].content[0].text = "수정"
    let splice = WorkspaceSplice(from: rows, to: edited)!
    precondition(splice.runs.count == 2 && splice.runs[0].removed == [rows[1].id])
    let revision = try store.save(doc.id, revision: doc.revision, splice: splice)
    let saved = try store.load(doc.id)
    let change = try SyncOperation.decode(store.pendingSync()!).changes[0]
    let pending = try store.db.one("SELECT mergeable FROM sync_pending") { try $0.number(0) }
    precondition(saved.rows == edited && revision == doc.revision + 1 && saved.revision == revision)
    precondition(pending == 0 && change.removed == [rows[1].id])
    precondition(Set(change.rows.map(\.id)) == [rows[4].id, added.id, rows[5].id, rows[6].id])
}
