import AppKit

// Compare the composed plan with a direct array edit after each step, including
// changes inside earlier insertions, deletions at shared edges and shifted text.
private func checkComposedEdits() {
    var seed: UInt64 = 6
    func pick(_ count: Int) -> Int {
        seed = 2862933555777941757 &* seed &+ 3037000493
        return Int(seed >> 32) % count
    }
    func identity(_ row: WorkspaceRow) -> WorkspaceRowIdentity {
        WorkspaceRowIdentity(id: row.id, depth: row.depth)
    }
    func make(_ name: String) -> WorkspaceRow {
        WorkspaceRow(id: name, depth: 0, content: [.init(type: .text, text: name)])
    }

    let original = (0..<256).map { make(String($0)) }
    for trial in 0..<64 {
        var rows = original
        var edits = WorkspaceEdits()
        for step in 0..<24 {
            let start = pick(rows.count)
            let keep = pick(2)
            let limit = min(rows.count, start + keep + pick(4))
            let inserted = (0..<pick(4)).map { make("새\(step)-\($0)") }
            let removed = rows[start..<limit].map(identity)
            edits.record(.replace(start: start, removed: removed, inserted: keep + inserted.count))
            if keep == 1 { rows[start].content[0].text = "분할 \(step)" }
            rows.replaceSubrange((start + keep)..<limit, with: inserted)
            let index = pick(rows.count)
            rows[index].content[0].text = "입력 \(step)"
            edits.record(.content(index))

            let (regions, content) = edits.merged()!
            guard let splice = WorkspaceSplice(regions: regions, content: content, count: rows.count,
                                               identity: { identity(rows[$0]) }, row: { rows[$0] }) else {
                preconditionFailure("형제 변경 구간을 찾지 못함")
            }
            var applied = original
            for run in splice.runs {
                let range = run.start..<(run.start + run.removed.count)
                precondition(applied[range].map(\.id) == run.removed)
                applied.replaceSubrange(range, with: run.inserted)
            }
            for update in splice.updated {
                let index = applied.firstIndex { $0.id == update.id }!
                applied[index] = update
            }
            precondition(applied == rows, "구간 병합 \(trial)회 \(step)단계")
        }
    }
}

// An untouched middle can be arbitrarily long. Only the insertion, its
// neighbors, the deletion boundary and the distant text edit should be read.
private func checkSparseVisits() {
    var edits = WorkspaceEdits()
    edits.record(.replace(start: 900_000, removed: [.init(id: "삭제", depth: 0)], inserted: 0))
    edits.record(.content(500_000))
    edits.record(.replace(start: 1, removed: [], inserted: 1))
    let (regions, content) = edits.merged()!
    var identities = Set<Int>()
    var exported = Set<Int>()
    let plan = WorkspaceSplice(regions: regions, content: content, count: 1_000_000, identity: { index in
        identities.insert(index)
        return WorkspaceRowIdentity(id: String(index), depth: 0)
    }, row: { index in
        exported.insert(index)
        return WorkspaceRow(id: String(index), depth: 0, content: [])
    })
    precondition(plan?.runs.count == 2 && plan?.updated.count == 1)
    precondition(identities == [0, 1, 2, 900_000, 900_001] && exported == [1, 500_001])
    for _ in 0..<63 { edits.record(.replace(start: 0, removed: [], inserted: 1)) }
    precondition(edits.merged() == nil && !edits.isEmpty)
}

private func checkIDPages() {
    var ids = WorkspaceIDs()
    for key in UInt64(1)...300 { ids[key] = String(key) }
    let captured = ids
    for key in UInt64(128)...255 { ids[key] = nil }
    ids[128] = nil
    ids[127] = "교체"
    ids[UInt64.max - 1] = "멀리"
    precondition(ids.count == 173 && ids[127] == "교체" && ids[128] == nil && ids[255] == nil)
    precondition(ids[256] == "256" && ids[UInt64.max - 1] == "멀리")
    ids[255] = "다시"
    precondition(ids.count == 174 && ids[255] == "다시")
    precondition(captured.count == 300 && captured[UInt64.max - 1] == nil)
    for key in UInt64(1)...300 { precondition(captured[key] == String(key)) }
}

@MainActor
private func checkIDUndo(_ editor: OutlineEditor, rows: [WorkspaceRow]) throws {
    let source = editor.outline.rows
    let captured = try editor.workspaceExport()
    // Join across two page boundaries, retaining both the old tree and its ID map.
    for index in [255, 127] {
        editor.setSelectedRange(NSRange(location: editor.lines[index].start, length: 0))
        editor.deleteBackward(nil)
    }
    let joined = try editor.workspaceRows()
    var expected = rows.map(\.id)
    expected.remove(at: 255)
    expected.remove(at: 127)
    precondition(joined.map(\.id) == expected)
    let prior = try captured.rows(source)
    precondition(prior == rows)
    for _ in 0..<2 { editor.undo(nil) }
    let undone = try editor.workspaceRows()
    precondition(undone == rows)
    for _ in 0..<2 { editor.redo(nil) }
    let redone = try editor.workspaceRows()
    precondition(redone == joined)
    for _ in 0..<2 { editor.undo(nil) }
}

@MainActor
func checkWorkspaceEdits(in store: WorkspaceStore) async throws {
    checkIDPages()
    checkComposedEdits()
    checkSparseVisits()
    let rows = (0..<300).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가\($0)")]) }
    let doc = try store.create(.document, name: "변경 추적", parent: nil, rows: rows)
    let session = try DocumentSession(id: doc.id, snapshot: store.load(doc.id), store: store)
    let host = NSWindow(contentRect: session.scroll.frame, styleMask: .titled, backing: .buffered, defer: false)
    host.contentView = session.scroll
    let editor = session.editor
    host.makeFirstResponder(editor)
    host.undoManager!.groupsByEvent = false
    editor.allowsMotion = false
    editor.onWorkspaceChange = { [weak session] in session?.changed($0) }
    try checkIDUndo(editor, rows: rows)
    try session.save(to: store)
    precondition(!session.dirty && session.revision == doc.revision)
    func select(_ row: Int) {
        editor.setSelectedRange(NSRange(location: editor.lines[row].start + 1, length: 0))
    }
    let here = NSRange(location: NSNotFound, length: 0)
    // A single disjoint selection spans more than the structural tracking limit.
    let selections = [3, 288].map { NSRange(location: editor.lines[$0].start, length: 1) }
    editor.editSelections(selections)
    let note = try session.beginAutosave()
    precondition(note == nil && session.dirty)
    try await session.autosave(to: store)
    let partial = try store.load(doc.id)
    let afterSelection = try editor.workspaceRows()
    precondition(afterSelection == partial.rows && partial.rows[3].content[0].text == "3")
    precondition(partial.rows[288].content[0].text == "288")
    editor.undo(nil)
    try session.save(to: store)
    let restored = try store.load(doc.id)
    precondition(restored.rows == rows)
    select(50)
    editor.insertText("본문", replacementRange: here)
    select(90)
    editor.insertNewline(nil)
    let discarded = editor.workspaceRowID
    editor.undo(nil)
    select(90)
    editor.insertNewline(nil)
    precondition(discarded != editor.workspaceRowID)
    editor.insertText("추가", replacementRange: here)
    select(0)
    editor.insertNewline(nil)
    let expected = try editor.workspaceRows()
    let prepared = try await session.beginAutosave()!.prepare()
    guard case .splice(let plan) = prepared.changes else { preconditionFailure("부분 저장이 필요함") }
    precondition(plan.runs.map(\.start) == [1, 92])
    precondition(Set(plan.updated.map(\.id)) == Set([rows[0].id, rows[50].id, rows[90].id]))
    precondition(plan.runs[1].inserted == [expected[92]])

    // Later structural edits use the captured tree even before SQLite commits.
    select(25)
    editor.insertNewline(nil)
    let commit = try session.submit(to: store, prepared: prepared)
    try session.finish(commit, in: store)
    let saved = try store.load(doc.id)
    precondition(saved.rows == expected && session.dirty)
    try await session.autosave(to: store)
    let later = try store.load(doc.id)
    let latest = try editor.workspaceRows()
    precondition(later.rows == latest && later.revision == saved.revision + 1 && !session.dirty)

    // A depth change cannot reuse the old sibling interval.
    select(2)
    editor.insertTab(nil)
    let moved = try await session.beginAutosave()!.prepare()
    guard case .full(let full) = moved.changes else { preconditionFailure("부모 변경을 부분 저장함") }
    let movedRows = try editor.workspaceRows()
    precondition(movedRows == full && full[2].depth == 1)
    try session.save(to: store)
    let stored = try store.load(doc.id)
    precondition(stored.rows == movedRows)
    print("편집 구간 누적·본문 좌표 이동, 삭제 ID 재사용 방지와 저장 중 구조 편집 통과")
}
