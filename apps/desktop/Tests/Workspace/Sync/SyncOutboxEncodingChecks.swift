import Foundation

func checkSyncOutboxEncoding() throws {
    let root = UUID().uuidString
    let asset = SyncAsset(hash: String(repeating: "b", count: 64), size: 100, format: "application/pdf")
    func row(_ text: String, id: String = UUID().uuidString, parent: String? = nil, position: Int = 0) -> SyncRow {
        SyncRow(id: id, parent: parent, rank: RowRank.legacy(Int64(position)), content: [.init(type: .text, text: text)])
    }
    let rows = [
        row("", id: root),
        row("가 가 👩🏽‍💻 / e\u{301}", parent: root),
        row(#""rows":[]\path"#, parent: root, position: 1),
        row("\t\n\u{1f}", parent: root, position: 2),
        SyncRow(id: UUID().uuidString, parent: nil, rank: "a",
                content: [.init(type: .text, text: "설명", caption: "메모")]),
        SyncRow(id: UUID().uuidString, parent: nil, rank: "b",
                content: [.init(type: .style, style: .code, language: "swift"),
                          .init(type: .text, text: "가\n나"), .init(type: .file, assetID: asset.hash)]),
        row("끝", position: 3)
    ]
    func check(_ rows: [SyncRow], seed: Bool = false, multiple: Bool = false) throws {
        func change() -> SyncChange {
            SyncChange(id: UUID().uuidString, base: seed ? nil : UUID().uuidString, kind: "document",
                       parent: UUID().uuidString, name: #"원고 "rows":[] 📝"#, asset: nil,
                       rows: rows, removed: [UUID().uuidString])
        }
        let op = SyncOperation(workspace: UUID().uuidString, operation: UUID().uuidString, seed: seed,
                               changes: multiple ? [change(), change()] : [change()], assets: [asset])
        let payload = try op.outboxPayload()
        let reference = try op.encoded()
        precondition(payload.utf8.elementsEqual(reference.utf8))
        let decoded = try SyncOperation.decode(payload)
        precondition(decoded == op)
    }
    try check(rows)
    try check(rows, seed: true)
    try check(rows, multiple: true)
    try check([rows[0]])
    try check([row("A", id: root + "\0\""), row("B", parent: "\""), row("C", position: 3)])
    try check((0..<1_000).map { row("형제 \($0)", position: $0) })
}
