import AppKit

@MainActor
private func withWorkspace(_ run: (WorkspaceStore, WorkspaceWindow) throws -> Void) throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        try? files.removeItem(at: url)
        UserDefaults.standard.removeObject(forKey: "r6.document." + store.id)
        UserDefaults.standard.removeObject(forKey: "r6.recent." + store.id)
    }
    let controller = WorkspaceWindow(store: store)
    defer { controller.close() }
    try run(store, controller)
}

@MainActor
private func measure(_ name: String, _ action: (Int) throws -> Void, setup: (Int) -> Void = { _ in }) rethrows {
    var times: [Double] = []
    for i in 0..<20 {
        try autoreleasepool {
            setup(i)
            let start = CACurrentMediaTime()
            try action(i)
            times.append((CACurrentMediaTime() - start) * 1000)
            CATransaction.flush()
        }
    }
    print(String(format: "%@ 20회 p95 %.2f ms", name, times.sorted()[18]))
}

@MainActor
func benchmarkWorkspace() throws {
    try withWorkspace { store, controller in
        let body = String(repeating: "다음 회의 준비", count: 5)
        let rows = (0..<10_000).map { _ in WorkspaceRow(depth: 0, content: [.init(type: .text, text: body)]) }
        let item = try store.create(.document, name: "회의록", parent: nil, rows: rows)
        let start = CACurrentMediaTime()
        try controller.openDocument(item.id)
        print(String(format: "1만 행 문서 첫 열기 1회 %.2f ms", (CACurrentMediaTime() - start) * 1000))
        let view = controller.editor!
        let here = NSRange(location: NSNotFound, length: 0)
        try measure("1만 행에서 한 글자 변경 후 저장", { _ in try controller.saveCurrent(commitInput: false) },
                    setup: { _ in view.insertText("가", replacementRange: here) })
        let saved = try store.load(item.id)
        precondition(saved.rows[0].content[0].text == String(repeating: "가", count: 20) + body)
        measure("입력 실행 취소", { _ in view.undo(nil) })
        precondition(view.outline.rows[0].text == body)
        measure("입력 다시 실행", { _ in view.redo(nil) })
        precondition(view.outline.rows[0].text == saved.rows[0].content[0].text)
        measure("행 서식 변경", { i in view.changeStyle(i.isMultiple(of: 2) ? .heading2 : .normal, at: 0) })
        view.changeStyle(.code, at: 0)
        measure("코드 블록 Return", { _ in view.insertNewline(nil) })
        precondition(view.outline.rows[0].text.unicodeScalars.filter { $0 == "\u{2028}" }.count == 20)
        try controller.saveCurrent()
        try measure("1만 행 편집기 로드", { _ in try view.loadWorkspace(rows) })
        try measure("1만 행 SQLite 읽기", { _ in _ = try store.load(item.id) })
        let a = try store.create(.document, name: "일지", parent: nil)
        let b = try store.create(.document, name: "계획", parent: nil)
        try store.db.transaction {
            for i in 1...2_000 {
                try store.db.run("INSERT INTO entries(id,name,kind,revision) VALUES(?,?,'folder',0)",
                                 [UUID().uuidString, "폴더 \(i)"])
            }
        }
        try controller.openDocument(a.id)
        try controller.openDocument(b.id)
        try measure("항목 2천 개에서 캐시된 문서 전환", { i in
            try controller.openDocument(i.isMultiple(of: 2) ? a.id : b.id)
        })
    }
}

// Measure sibling position updates separately from editing.
@MainActor
func benchmarkStructuralSaves() throws {
    try benchmarkStructuralSaves(sync: false)
    try benchmarkStructuralSaves(sync: true)
}

@MainActor
private func benchmarkStructuralSaves(sync: Bool) throws {
    try withWorkspace { store, controller in
        let body = String(repeating: "다음 회의 준비", count: 5)
        let rows = (0..<10_000).map { index in
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(index) " + body)])
        }
        let item = try store.create(.document, name: "회의록", parent: nil, rows: rows)
        if sync {
            try store.enableSync(server: "https://example.org", workspace: store.id, publish: true)
            let seed = try store.pendingSync()!
            try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])
        }
        let label = sync ? "동기화 대기열 포함 " : ""
        try controller.openDocument(item.id)
        let view = controller.editor!
        @MainActor func save(_: Int) throws { try controller.saveCurrent(commitInput: false) }
        for (name, offset) in [("첫 행", view.outline.rows[0].text.utf16.count), ("끝 행", view.string.utf16.count)] {
            try measure(label + name + " 다음에 행 추가·삭제 후 저장", save, setup: { i in
                if i.isMultiple(of: 2) {
                    view.setSelectedRange(NSRange(location: offset, length: 0))
                    view.insertNewline(nil)
                } else {
                    view.deleteBackward(nil)
                }
                precondition(view.outline.rows.count == (i.isMultiple(of: 2) ? 10_001 : 10_000))
            })
        }
        try measure(label + "서식 변경 후 저장", save, setup: { i in
            view.changeStyle(i.isMultiple(of: 2) ? .heading2 : .normal, at: 0)
        })
        let snapshot = try store.load(item.id)
        precondition(snapshot.rows == rows)
        if sync {
            let count = try store.db.one("SELECT count(*) FROM sync_outbox") { try $0.number(0) }
            let first = try SyncOperation.decode(store.pendingSync()!)
            precondition(count == 60 && first.changes[0].rows.count == 1)
            return
        }
        try measure("서로 다른 1만 행 SQLite 읽기", { _ in _ = try store.load(item.id) })
        var attached = rows
        attached[0].content.append(.init(type: .file, assetID: "test", name: "검토.pdf"))
        let content = WorkspaceContent()
        let outline = try content.load(attached)
        try measure("첨부 하나가 있는 1만 행 내보내기", { _ in _ = try content.rows(outline.rows) })
        let exported = try content.rows(outline.rows)
        precondition(exported == attached)
    }
}

// Use the same capture, preparation and commit as the timer, excluding its one-second wait.
@MainActor
func benchmarkAutosave() async throws {
    for edit in AutosaveEdit.allCases { try await benchmarkAutosave(edit) }
}

private enum AutosaveEdit: String, CaseIterable {
    case typing = "한 글자"
    case single = "첫 행 뒤 한 구간"
    case multiple = "첫 행 뒤와 문서 중간 두 구간"

    @MainActor
    func apply(to view: OutlineEditor, adding: Bool) {
        if self == .typing {
            view.setSelectedRange(NSRange(location: 0, length: adding ? 0 : 1))
            view.insertText(adding ? "가" : "", replacementRange: NSRange(location: NSNotFound, length: 0))
            return
        }
        // Insert from the end and delete from the front to keep both offsets stable.
        let positions = self == .single ? [1] : (adding ? [5_000, 1] : [1, 5_000])
        for index in positions {
            let offset = view.lines[index].start - (adding ? 1 : 0)
            view.setSelectedRange(NSRange(location: offset, length: 0))
            if adding { view.insertNewline(nil) }
            else { view.deleteBackward(nil) }
        }
    }
}

@MainActor
private func benchmarkAutosave(_ edit: AutosaveEdit) async throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let text = String(repeating: "다음 회의 준비", count: 5)
    let rows = (0..<10_000).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\($0) " + text)]) }
    let doc = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    try store.enableSync(server: "https://example.org", workspace: store.id, publish: true)
    let seed = try store.pendingSync()!
    try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])
    let session = try DocumentSession(id: doc.id, snapshot: store.load(doc.id), store: store)
    let host = NSWindow(contentRect: session.scroll.frame, styleMask: .titled, backing: .buffered, defer: false)
    host.contentView = session.scroll
    let view = session.editor
    host.makeFirstResponder(view)
    view.allowsMotion = false
    view.onWorkspaceChange = { [weak session] in session?.changed($0) }
    // Measure a burst independently of timer wakeups and SQLite commits.
    measure(edit.rawValue + " 연속 편집", { i in edit.apply(to: view, adding: i.isMultiple(of: 2)) })
    try session.save(to: store)
    precondition(session.revision == doc.revision)
    var main: [Double] = [], preparation: [Double] = [], total: [Double] = []
    for i in 0..<20 {
        edit.apply(to: view, adding: i.isMultiple(of: 2))
        // Let AppKit service the edit before the timer would fire. Exclude this wait.
        try await Task.sleep(for: .milliseconds(25))
        let captured, ready, submitted, committed: CFTimeInterval
        let start = CACurrentMediaTime()
        do {
            let snapshot = try session.beginAutosave()
            captured = CACurrentMediaTime()
            let prepared = try await snapshot?.prepare()
            ready = CACurrentMediaTime()
            let commit = try session.submit(to: store, prepared: prepared)
            submitted = CACurrentMediaTime()
            await commit.finished()
            committed = CACurrentMediaTime()
            try session.finish(commit, in: store)
        }
        let end = CACurrentMediaTime()
        main.append(((captured - start) + (submitted - ready) + (end - committed)) * 1000)
        preparation.append((ready - captured) * 1000)
        total.append((end - start) * 1000)
        CATransaction.flush()
    }
    let saved = try store.load(doc.id)
    let payload = try store.pendingSync()!
    let first = try SyncOperation.decode(payload).changes[0]
    let queued = try store.db.one("SELECT count(*) FROM sync_outbox") { try $0.number(0) }
    precondition(saved.rows == rows && queued == 20 && !session.dirty)
    precondition(first.rows.count == (edit == .multiple ? 2 : 1))
    print(String(format: "%@ 자동 저장 메인 스레드 20회 p95 %.3f ms", edit.rawValue, main.sorted()[18]))
    print(String(format: "%@ 자동 저장 준비 20회 p95 %.3f ms", edit.rawValue, preparation.sorted()[18]))
    print(String(format: "%@ 자동 저장 전체 20회 p95 %.3f ms", edit.rawValue, total.sorted()[18]))
    if edit == .single { print("첫 행 뒤 삽입 전송 본문", payload.utf8.count, "bytes") }
}
