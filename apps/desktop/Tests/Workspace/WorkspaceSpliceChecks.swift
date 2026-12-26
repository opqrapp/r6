import AppKit

private func siblingRows() -> [WorkspaceRow] {
    [0, 1, 1, 2, 1, 0, 1, 1, 0].enumerated().map { i, depth in
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: "가\(i)")])
    }
}

private func mixedSplice(_ rows: [WorkspaceRow]) -> (WorkspaceSplice, [WorkspaceRow]) {
    // Replace one leaf, insert after a subtree, delete from a different parent, and edit a distant root.
    var edited = rows
    edited[1] = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "교체")])
    edited.remove(at: 7)
    edited.insert(WorkspaceRow(depth: 1, content: [.init(type: .text, text: "사이")]), at: 4)
    edited[8].content[0].text = "가8"
    let splice = WorkspaceSplice(from: rows, to: edited)!
    precondition(splice.runs.map(\.start) == [1, 4, 8])
    let replace = splice.runs[0], insert = splice.runs[1], delete = splice.runs[2]
    precondition(replace.depth == 1 && replace.previous?.depth == 0)
    precondition(replace.previous?.id == rows[0].id && replace.right == rows[2].id)
    precondition(replace.removed == [rows[1].id] && replace.inserted == [edited[1]])
    precondition(insert.depth == 1 && insert.previous?.depth == 2)
    precondition(insert.previous?.id == rows[3].id && insert.right == rows[4].id)
    precondition(insert.removed.isEmpty && insert.inserted == [edited[4]])
    precondition(delete.depth == 1 && delete.previous?.depth == 1)
    precondition(delete.previous?.id == rows[6].id && delete.right == nil)
    precondition(delete.removed == [rows[7].id] && delete.inserted.isEmpty)
    precondition(splice.updated == [edited[8]] && splice.updated[0].content[0].text!.utf8.elementsEqual("가8".utf8))
    return (splice, edited)
}

@MainActor
func checkWorkspaceSplices() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: directory, create: true)
    defer {
        clearNavigationHistory(store)
        try? FileManager.default.removeItem(at: directory)
    }
    try checkSpreadEdits(store)
    try checkAncestorBoundary(store)
    let rows = siblingRows()
    let doc = try store.create(.document, name: "형제", parent: nil, rows: rows)
    var expanded = rows
    expanded.insert(contentsOf: [WorkspaceRow(depth: 1, content: [.init(type: .text, text: "추가")]),
                                 WorkspaceRow(depth: 1, content: [.init(type: .text, text: "둘")])], at: 2)
    let addition = WorkspaceSplice(from: rows, to: expanded)!
    precondition(addition.runs.count == 1 && addition.updated.isEmpty)
    let run = addition.runs[0]
    precondition(run.depth == 1 && run.previous?.id == rows[1].id && run.right == rows[2].id)
    precondition(run.inserted == Array(expanded[2...3]) && run.removed.isEmpty)
    let deletion = WorkspaceSplice(from: expanded, to: rows)!
    precondition(deletion.runs.count == 1 && deletion.updated.isEmpty)
    precondition(deletion.runs[0].removed == run.inserted.map(\.id))
    precondition(deletion.runs[0].previous?.id == run.previous?.id && deletion.runs[0].right == run.right)

    // Inserting a new parent adopts an existing child. A position shift alone cannot do that.
    var adopted = rows
    adopted.insert(WorkspaceStore.blankRow(), at: 1)
    precondition(WorkspaceSplice(from: rows, to: adopted) == nil)
    precondition(WorkspaceSplice(from: adopted, to: rows) == nil)
    precondition(WorkspaceSplice(from: rows, to: expanded + [expanded[2]]) == nil)
    precondition(WorkspaceSplice(from: rows, to: expanded + [rows[1]]) == nil)
    var moved = expanded
    moved.swapAt(1, 6)
    precondition(WorkspaceSplice(from: rows, to: moved) == nil)

    let revision = try store.save(doc.id, revision: doc.revision, splice: addition)
    let inserted = try store.load(doc.id)
    precondition(inserted.rows == expanded)
    do {
        _ = try store.save(doc.id, revision: doc.revision, splice: deletion)
        preconditionFailure("오래된 구조 변경을 허용함")
    } catch WorkspaceStoreError.conflict {}
    let original = try store.save(doc.id, revision: revision, splice: deletion)
    let (mixed, expected) = mixedSplice(rows)
    // The first two runs are valid, but the last deletion targets a different sibling.
    var stale = rows
    stale[7].id = UUID().uuidString
    do {
        let plan = WorkspaceSplice(from: stale, to: expected)!
        _ = try store.save(doc.id, revision: original, splice: plan)
        preconditionFailure("마지막 구간의 삭제 대상이 달라진 변경을 허용함")
    } catch WorkspaceStoreError.conflict {}
    let rejected = try store.load(doc.id)
    precondition(rejected.rows == rows && rejected.revision == original)
    let next = try store.save(doc.id, revision: original, splice: mixed)
    let edited = try store.load(doc.id)
    precondition(edited.rows == expected && next == original + 1 && edited.revision == next)
    precondition(edited.rows[8].content[0].text!.utf8.elementsEqual("가8".utf8))
    let reverse = WorkspaceSplice(from: edited.rows, to: rows)!
    _ = try store.save(doc.id, revision: next, splice: reverse)
    let restored = try store.load(doc.id)
    precondition(restored.rows == rows && restored.rows[8].content[0].text!.utf8.elementsEqual("가8".utf8))

    try store.enableSync(server: "https://example.org", workspace: store.id, publish: true)
    let seed = try store.pendingSync()!
    try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])
    let host = WorkspaceWindow(store: store)
    defer { host.close() }
    try host.openDocument(doc.id)
    let view = host.editor!
    view.allowsMotion = false
    view.setSelectedRange(NSRange(location: view.lines[1].start + 1, length: 0))
    view.insertNewline(nil)
    view.setSelectedRange(NSRange(location: view.lines[7].start + 1, length: 0))
    view.insertNewline(nil)
    let split = try view.workspaceRows()
    let plan = WorkspaceSplice(from: rows, to: split)!
    precondition(plan.runs.map(\.depth) == [1, 1])
    precondition(plan.runs.map { $0.previous?.id } == [rows[1].id, rows[6].id])
    precondition(plan.updated == [split[1], split[7]])
    // Both splits, their text edits and the revision must roll back together.
    try store.db.execute("""
        CREATE TEMP TRIGGER reject_splice BEFORE INSERT ON sync_outbox
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    do {
        try host.saveCurrent(commitInput: false)
        preconditionFailure("동기화 기록 없이 저장 완료")
    } catch WorkspaceStoreError.sqlite {}
    let unchanged = try store.load(doc.id)
    let pending = try store.pendingSync()
    precondition(unchanged.rows == rows && unchanged.revision == restored.revision)
    precondition(pending == nil && host.window!.isDocumentEdited)
    try store.db.execute("DROP TRIGGER reject_splice")
    view.insertText("후속", replacementRange: NSRange(location: NSNotFound, length: 0))
    let retry = try view.workspaceRows()
    precondition(retry[8].content[0].text == "후속6")
    try host.saveCurrent(commitInput: false)
    let saved = try store.load(doc.id)
    precondition(saved.rows == retry && saved.revision == restored.revision + 1)
    do {
        let undo = WorkspaceSplice(from: retry, to: rows)!
        _ = try store.save(doc.id, revision: restored.revision, splice: undo)
        preconditionFailure("오래된 여러 구간 변경을 허용함")
    } catch WorkspaceStoreError.conflict {}
    let queued = try store.db.query("SELECT payload FROM sync_outbox") { try $0.string(0) }
    precondition(queued.count == 1)
    let operation = try SyncOperation.decode(queued[0])
    precondition(operation.changes.count == 1)
    let change = operation.changes[0]
    let sent = Dictionary(uniqueKeysWithValues: change.rows.map { ($0.id, $0) })
    precondition(change.removed.isEmpty && sent.count == 4)
    for index in [1, 7] {
        let before = sent[retry[index].id]!, after = sent[retry[index + 1].id]!
        precondition(before.rank < after.rank && before.parent == after.parent)
        precondition(before.content == retry[index].content && after.content == retry[index + 1].content)
    }
    let flag = try store.db.one("SELECT mergeable FROM sync_pending") { try $0.number(0) }
    precondition(flag == 1)
    for _ in 0..<3 { view.undo(nil) }
    try host.saveCurrent()
    let undone = try store.load(doc.id)
    precondition(undone.rows == rows)
    print("여러 구간 교체·추가·삭제, 동기화 실패 후 추가 입력과 실행 취소 통과")
}

@MainActor
func checkSiblingSync(sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    let a = sender.store, b = receiver.store
    let rows = (0..<256).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의 \($0)")]) }
    let doc = try a.create(.document, name: "형제 순서", parent: nil, rows: rows)
    let host = WorkspaceWindow(store: a)
    defer {
        host.close()
        clearNavigationHistory(a)
    }
    try host.openDocument(doc.id)
    let editor = host.editor!
    editor.allowsMotion = false
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.insertNewline(nil)
    try host.saveCurrent(commitInput: false)
    let split = try editor.workspaceRows()
    try await sender.synchronize()
    try await receiver.synchronize()
    guard try b.load(doc.id).rows == split, try a.pendingSync() == nil else { throw SyncFailure.invalid }
    editor.undo(nil)
    try host.saveCurrent()
    try await sender.synchronize()
    try await receiver.synchronize()
    guard try b.load(doc.id).rows == rows, try a.syncCursor() == b.syncCursor() else { throw SyncFailure.invalid }
    print("문서 앞쪽 분할과 실행 취소 후 서버 및 두 기기의 형제 순서 일치 통과")
    try await checkConcurrentInsertions(doc.id, sender: sender, receiver: receiver)
    try await checkMixedSpliceSync(sender: sender, receiver: receiver)
}

@MainActor
private func checkMixedSpliceSync(sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    let a = sender.store, b = receiver.store
    let rows = siblingRows()
    let doc = try a.create(.document, name: "혼합 편집", parent: nil, rows: rows)
    try await sender.synchronize()
    try await receiver.synchronize()
    let cursor = try a.syncCursor()
    let (mixed, expected) = mixedSplice(rows)
    let revision = try a.save(doc.id, revision: doc.revision, splice: mixed)
    let operation = try SyncOperation.decode(a.pendingSync()!)
    let flag = try a.db.one("SELECT mergeable FROM sync_pending") { try $0.number(0) }
    precondition(revision == doc.revision + 1 && operation.changes.count == 1 && flag == 0)
    let change = operation.changes[0]
    precondition(change.id == doc.id && change.removed == [rows[1].id, rows[7].id].sorted())
    precondition(change.rows.count == 3 && Set(change.rows.map(\.id)) == Set([1, 4, 8].map { expected[$0].id }))
    try await sender.synchronize()
    try await receiver.synchronize()
    let remote = try b.load(doc.id)
    guard remote.rows == expected, remote.rows[8].content[0].text!.utf8.elementsEqual("가8".utf8),
          try a.pendingSync() == nil, try a.syncCursor() == cursor + 1, try b.syncCursor() == cursor + 1
    else { throw SyncFailure.invalid }
    let reverse = WorkspaceSplice(from: remote.rows, to: rows)!
    _ = try b.save(doc.id, revision: remote.revision, splice: reverse)
    try await receiver.synchronize()
    try await sender.synchronize()
    let restored = try a.load(doc.id)
    guard restored.rows == rows, restored.rows[8].content[0].text!.utf8.elementsEqual("가8".utf8),
          try b.pendingSync() == nil, try b.syncCursor() == cursor + 2, try a.syncCursor() == cursor + 2
    else { throw SyncFailure.invalid }
    print("여러 부모의 교체·추가·삭제와 한글 자모 변경을 단일 이벤트로 양방향 동기화 통과")
}

@MainActor
private func checkSpreadEdits(_ store: WorkspaceStore) throws {
    let rows = (0..<128).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: String($0))]) }
    let doc = try store.create(.document, name: "여러 위치", parent: nil, rows: rows)
    var next = rows
    for i in stride(from: 120, through: 0, by: -16) { next.insert(WorkspaceStore.blankRow(), at: i) }
    let splice = WorkspaceSplice(from: rows, to: next)!
    precondition(splice.runs.count == 8)
    let revision = try store.save(doc.id, revision: doc.revision, splice: splice)
    let saved = try store.load(doc.id)
    precondition(saved.rows == next && saved.revision == revision)
    let reversed = WorkspaceSplice(from: saved.rows, to: rows)!
    _ = try store.save(doc.id, revision: revision, splice: reversed)
    let restored = try store.load(doc.id)
    precondition(restored.rows == rows)

    let dense = rows.flatMap { [$0, WorkspaceStore.blankRow()] }
    precondition(WorkspaceSplice(from: rows, to: dense) == nil)
    let noChange = WorkspaceSplice(from: rows, to: rows)!
    let unchanged = try store.save(doc.id, revision: restored.revision, splice: noChange)
    precondition(unchanged == restored.revision)

    // Exhaust the last gap after seven insertions have shifted its final index.
    let prefix = try RowRank.initial(119)
    let tight = prefix + String(repeating: "1", count: 511 - prefix.utf8.count)
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight, rows[119].id])
    try store.db.run("UPDATE rows SET rank=? WHERE id=?", [tight + "1", rows[120].id])
    let revisionAfterReset = try store.save(doc.id, revision: unchanged, splice: splice)
    let reset = try store.load(doc.id)
    precondition(reset.rows == next && revisionAfterReset == unchanged + 1)
}

@MainActor
private func checkAncestorBoundary(_ store: WorkspaceStore) throws {
    let chain = (0...WorkspaceSplice.maxClimb).map {
        WorkspaceRow(depth: $0, content: [.init(type: .text, text: String($0))])
    }
    let tail = WorkspaceStore.blankRow()
    let rows = chain + [tail]
    let doc = try store.create(.document, name: "깊은 가지", parent: nil, rows: rows)
    let first = WorkspaceStore.blankRow(), middle = WorkspaceStore.blankRow()
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "첫 자식")])
    let next = [first] + chain + [middle, tail, child]
    let splice = WorkspaceSplice(from: rows, to: next)!
    precondition(splice.runs.count == 3 && splice.runs[0].previous == nil)
    let gap = splice.runs[1]
    precondition(gap.depth == 0 && gap.previous?.id == chain.last!.id && gap.right == tail.id)
    precondition(splice.runs[2].depth == 1 && splice.runs[2].previous?.id == tail.id)
    let revision = try store.save(doc.id, revision: doc.revision, splice: splice)
    let saved = try store.load(doc.id)
    precondition(saved.revision == revision && saved.rows == next)

    let roots = try store.db.query("""
        SELECT id,rank FROM rows WHERE document_id=? AND parent_id IS NULL ORDER BY rank
        """, [doc.id]) { try ($0.string(0), $0.string(1)) }
    precondition(roots.map { $0.0 } == [first.id, chain[0].id, middle.id, tail.id])
    let left = try RowRank.initial(0), right = try RowRank.initial(1)
    precondition(roots[1].1 == left && roots[3].1 == right)
    precondition(roots[0].1 < left && left < roots[2].1 && roots[2].1 < right)
}
