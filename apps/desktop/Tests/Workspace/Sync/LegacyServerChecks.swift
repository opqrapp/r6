import Foundation

@MainActor
func checkLegacyServerQueue() throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    try checkLegacyNames(fixture, conflict: false)
    try checkLegacyNames(fixture, conflict: true)
    try checkQueuedRename(fixture, conflict: false)
    try checkQueuedRename(fixture, conflict: true)
    let store = try fixture.store("old")
    let id = try store.create(.document, name: "이전 버전", parent: nil).id
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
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

@MainActor
private func checkLegacyNames(_ fixture: SyncServerFixture, conflict: Bool) throws {
    let label = conflict ? "이전 중복" : "이전 구분자"
    let store = try fixture.store(label)
    let first = try store.create(.document, name: "한\u{301}\u{0F75}", parent: nil)
    let second = try store.create(.document, name: "원래 이름", parent: nil)
    let old = conflict ? "한\u{0F71}\u{0F74}\u{301}" : "이전/\u{301}문서"
    do {
        try store.update(second.id, name: old, parent: nil)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.invalidEntry {}

    // Open a package left by an older client. Its original payload must survive until rejection.
    try store.db.run("UPDATE entries SET name=? WHERE id=?", [old, second.id])
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let copy = try fixture.store(label, create: false)
    guard let rejected = try copy.pendingSync() else { throw SyncFailure.invalid }
    do {
        _ = try copy.repairRejectedNames(rejected, conflict: conflict)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    try copy.update(second.id, name: "정정", parent: nil)
    try copy.update(first.id, name: "다른 문서", parent: nil)
    guard try copy.pendingSync() == rejected else { throw SyncFailure.invalid }
    let before = try copy.db.query("SELECT payload FROM sync_outbox ORDER BY position") { try $0.string(0) }
    guard try copy.repairRejectedNames(rejected, conflict: conflict),
          try !copy.repairRejectedNames(rejected, conflict: conflict) else { throw SyncFailure.invalid }
    let after = try copy.db.query("SELECT payload FROM sync_outbox ORDER BY position") { try $0.string(0) }
    var expected = try SyncOperation.decode(rejected)
    let index = expected.changes.firstIndex { $0.id == second.id }!
    expected.changes[index].name = "정정"
    if conflict {
        // Only in this case did both siblings collide in the original seed.
        let sibling = expected.changes.firstIndex { $0.id == first.id }!
        expected.changes[sibling].name = "다른 문서"
    }
    guard try SyncOperation.decode(after[0]) == expected,
          before.dropFirst().elementsEqual(after.dropFirst(), by: { $0.utf8.elementsEqual($1.utf8) }) else {
        throw SyncFailure.invalid
    }
    let prior = try copy.db.one("SELECT changes FROM sync_previous ORDER BY position LIMIT 1") { try $0.string(0) }
    guard try JSONDecoder().decode([SyncChange].self, from: Data(prior.utf8)).first?.name == "정정" else {
        throw SyncFailure.invalid
    }
    for (index, payload) in after.enumerated() {
        let event = try SyncEvent(seq: Int64(index + 1), payload: payload, digest: SyncEvent.hash(payload))
        try copy.receiveSync(event, files: [:])
    }
    guard try copy.pendingSync() == nil else { throw SyncFailure.invalid }
}

@MainActor
private func checkQueuedRename(_ fixture: SyncServerFixture, conflict: Bool) throws {
    let store = try fixture.store(conflict ? "기존 중복" : "기존 이름 사용")
    let first = try store.create(.document, name: "한\u{301}\u{0F75}", parent: nil)
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    func accept(_ seq: Int64) throws {
        guard let payload = try store.pendingSync() else { throw SyncFailure.invalid }
        try store.receiveSync(SyncEvent(seq: seq, payload: payload, digest: SyncEvent.hash(payload)), files: [:])
    }
    try accept(1)
    let second = try store.create(.document, name: "두 번째", parent: nil)
    guard let raw = try store.pendingSync() else { throw SyncFailure.invalid }
    var edit = try SyncOperation.decode(raw)
    let old = conflict ? "한\u{0F71}\u{0F74}\u{301}" : "이전/\u{301}문서"
    edit.changes[0].name = old
    let rejected = try edit.outboxPayload()
    try store.db.run("UPDATE entries SET name=? WHERE id=?", [old, second.id])
    try store.db.run("UPDATE sync_outbox SET payload=? WHERE operation=?", [rejected, edit.operation])

    // The server still has the first title. Both renames are behind the rejected creation.
    let target = conflict ? "새 안건" : first.name
    try store.update(first.id, name: "지난 안건", parent: nil)
    try store.update(second.id, name: target, parent: nil)
    guard try store.repairRejectedNames(rejected, conflict: conflict),
          let repaired = try store.pendingSync(),
          let name = try SyncOperation.decode(repaired).changes.first?.name,
          name.workspaceNameKey != first.name.workspaceNameKey, !name.hasWorkspaceSeparator,
          conflict ? name == target : name.hasPrefix("이름 변경 중") else { throw SyncFailure.invalid }
    for seq: Int64 in 2...4 { try accept(seq) }
    guard try store.pendingSync() == nil, try store.entries().map(\.name) == ["지난 안건", target] else {
        throw SyncFailure.invalid
    }
}
