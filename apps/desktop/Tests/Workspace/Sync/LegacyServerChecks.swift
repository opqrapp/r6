import Foundation

@MainActor
func checkLegacyServerQueue() throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("old")
    let id = try store.create(.document, name: "이전 버전", parent: nil).id
    try store.enableSync(server: "https://example.org", workspace: store.id, publish: true)
    let seed = try store.pendingSync()
    func edit(_ text: String) throws {
        let snapshot = try store.load(id)
        var rows = snapshot.rows
        rows[0].content = [.init(type: .text, text: text)]
        _ = try store.save(id, revision: snapshot.revision, rows: rows)
    }
    try edit("가")
    try edit("가나다")
    guard try store.prepareLegacyQueue(), try store.pendingSync() == seed else { throw SyncFailure.invalid }
    for seq in 1...3 {
        guard let raw = try store.pendingSync(), try !store.prepareLegacyQueue(), try store.pendingSync() == raw else {
            throw SyncFailure.invalid
        }
        let event = try SyncEvent(seq: Int64(seq), payload: raw, digest: SyncEvent.hash(raw))
        guard event.operation.changes.allSatisfy({ $0.rows.allSatisfy { $0.crdt == nil } }) else {
            throw SyncFailure.invalid
        }
        try store.receiveSync(event, files: [:])
    }
    guard try store.pendingSync() == nil else { throw SyncFailure.invalid }
    try edit("가👩🏽‍💻나다")
    guard let raw = try store.pendingSync(), let row = try SyncOperation.decode(raw).changes.first?.rows.first,
          row.crdt != nil, row.content.first?.text == "가👩🏽‍💻나다" else { throw SyncFailure.invalid }
    print("구형 서버의 작업 원문과 재시도 보존 및 업데이트 후 CRDT 전환 통과")
}
