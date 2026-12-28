import AppKit

@MainActor
func checkStructuralAutosave() async throws {
    try checkOutlineChanges()
    try await checkSaveIndicators()
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? files.removeItem(at: url) }
    try await checkWorkspaceEdits(in: store)
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")]),
                WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code),
                                                 .init(type: .text, text: "원본\n\u{e000}")])]
    let doc = try store.create(.document, name: "원고", parent: nil, rows: rows)
    let session = try DocumentSession(id: doc.id, snapshot: store.load(doc.id), store: store)
    let window = NSWindow(contentRect: session.scroll.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = session.scroll
    let editor = session.editor
    window.makeFirstResponder(editor)
    editor.allowsMotion = false
    editor.onWorkspaceChange = { [weak session] in session?.changed($0) }
    let here = NSRange(location: NSNotFound, length: 0)

    func autosave(_ prepared: WorkspaceAutosave.Prepared?) async throws {
        let commit = try session.submit(to: store, prepared: prepared)
        await commit.finished()
        let consumed = try session.finish(commit, in: store)
        precondition(consumed && !store.hasPendingWrite)
    }

    // Change the editor between capture and preparation, without relying on thread timing.
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    editor.insertNewline(nil)
    let beforeInput = try editor.workspaceRows()
    editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    let snapshot = try session.beginAutosave()!
    precondition(session.dirty && editor.hasMarkedText())
    editor.insertText("한\u{e001}", replacementRange: here)
    let afterInput = try editor.workspaceRows()
    let prepared = try await snapshot.prepare()
    try await autosave(prepared)
    let first = try store.load(doc.id)
    precondition(first.rows == beforeInput && first.rows != afterInput && session.dirty)
    let partial = try session.beginAutosave()
    precondition(partial == nil)
    try await autosave(nil)
    let typed = try store.load(doc.id)
    precondition(typed.rows == afterInput && !session.dirty)

    editor.insertNewline(nil)
    let split = try editor.workspaceRows()
    let pending = try session.beginAutosave()!
    editor.undo(nil)
    let prior = try await pending.prepare()
    try await autosave(prior)
    let intermediate = try store.load(doc.id)
    precondition(intermediate.rows == split && session.dirty)
    let undo = try await session.beginAutosave()!.prepare()
    try await autosave(undo)
    let undone = try store.load(doc.id)
    precondition(undone.rows == afterInput && !session.dirty)

    editor.insertNewline(nil)
    let stale = try await session.beginAutosave()!.prepare()
    let cancelled = Task { @MainActor in try await autosave(stale) }
    cancelled.cancel()
    do {
        try await cancelled.value
        preconditionFailure("취소된 저장을 반영함")
    } catch is CancellationError {}
    precondition(session.dirty && session.revision == undone.revision)
    editor.insertText("이후", replacementRange: here)
    let latest = try editor.workspaceRows()
    try session.save(to: store)
    do {
        try await autosave(stale)
        preconditionFailure("명시 저장 후 이전 자동 저장으로 덮어씀")
    } catch is CancellationError {}
    let explicit = try store.load(doc.id)
    precondition(explicit.rows == latest && !session.dirty)

    try await checkAutosaveCommitRace(session, in: store, document: doc.id)
    let beforeFailure = try store.load(doc.id)
    let queued = try store.pendingSync()
    editor.insertNewline(nil)
    let failed = try await session.beginAutosave()!.prepare()
    try store.db.execute("""
        CREATE TRIGGER reject_autosave BEFORE INSERT ON sync_outbox
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    do {
        try await autosave(failed)
        preconditionFailure("저장 실패 후 변경분을 버림")
    } catch WorkspaceStoreError.sqlite {}
    try store.db.execute("DROP TRIGGER reject_autosave")
    let rolledBack = try store.load(doc.id)
    let afterFailure = try store.pendingSync()
    precondition(session.dirty && session.revision == beforeFailure.revision)
    precondition(rolledBack.revision == beforeFailure.revision && rolledBack.rows == beforeFailure.rows)
    precondition(queued == afterFailure && !store.hasPendingWrite)
    editor.insertText("재시도", replacementRange: here)
    let retry = try await session.beginAutosave()!.prepare()
    try await autosave(retry)
    let retried = try store.load(doc.id)
    let expected = try editor.workspaceRows()
    precondition(retried.rows == expected && !session.dirty)

    editor.insertNewline(nil)
    let concurrent = try await session.beginAutosave()!.prepare()
    _ = try store.save(doc.id, revision: retried.revision, rows: rows)
    do {
        try await autosave(concurrent)
        preconditionFailure("자동 저장 중 다른 작성자의 변경을 덮어씀")
    } catch WorkspaceStoreError.conflict {}
    let external = try store.load(doc.id)
    precondition(external.rows == rows && session.dirty && session.revision == retried.revision)
    print("구조 자동 저장 중 한글 조합·입력, 실행 취소, 취소·명시 저장, 실패·재시도와 충돌 보호 통과")
}

@MainActor
func checkSaveIndicators() async throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? files.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let note = try store.create(.document, name: "초안", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    defer { owner.close() }
    precondition(owner.detail.status.accessibilityLabel()?.contains("초안") == true)
    let original = owner.paneLayout.activeTab!.id
    let other = try store.create(.document, name: "비교", parent: nil)
    try owner.refresh()
    try owner.openPaneTab(other.id)
    let otherTab = owner.paneLayout.activeTab!.id
    try owner.openPaneTab(note.id)
    owner.window?.setContentSize(NSSize(width: 1_200, height: 800))
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    owner.performPaneAction(.split(owner.paneLayout.activePane!, .right))
    let copy = owner.paneLayout.activeTab!.id
    let detached = owner.detachTab(copy, at: CGPoint(x: 250, y: 450))!
    defer { detached.close() }
    precondition(detached.current === owner.current && copy != original)
    let status = owner.detail.status
    let tabs = owner.paneView.tabs
    precondition(owner.paneLayout.activeTab?.id == original && tabs.count == 2)
    precondition(status.imagePosition == .imageOnly && status.image != nil)
    precondition(!owner.syncUI.button.isEnabled && owner.syncUI.button.image != nil)

    let gate = CommitGate()
    store.beforeAutosaveCommit = { gate.pause() }
    defer {
        gate.resume()
        store.beforeAutosaveCommit = nil
    }
    let here = NSRange(location: NSNotFound, length: 0)
    owner.editor!.insertText("입력", replacementRange: here)
    let task = owner.saves.tasks[note.id]!
    precondition(owner.saves.delayed.isEmpty && owner.window?.isDocumentEdited == true)
    precondition(detached.window?.isDocumentEdited == true)
    precondition(status.accessibilityLabel()?.contains("초안 · 저장 대기 중") == true)
    await gate.waitForWriter()
    for _ in 0..<100 {
        if owner.saves.delayed.contains(note.id) { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    precondition(tabs[original]?.toolTip?.contains("저장 대기 중") == true)
    precondition(detached.paneView.tabs[copy]?.toolTip?.contains("저장 대기 중") == true)
    precondition(tabs[otherTab]?.toolTip?.contains("저장 대기 중") == false)
    gate.resume()
    await task.value
    store.beforeAutosaveCommit = nil
    precondition(detached.window?.isDocumentEdited == false)
    precondition(detached.paneView.tabs[copy]?.toolTip?.contains("저장 대기 중") == false)
    precondition(owner.saves.delayed.isEmpty && !owner.current!.dirty)
    precondition(tabs.values.allSatisfy { $0.toolTip?.contains("저장 대기 중") == false })

    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    try store.db.execute("""
        CREATE TRIGGER reject_save BEFORE INSERT ON sync_outbox
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    owner.editor!.insertText("실패", replacementRange: here)
    do {
        try owner.saveCurrent()
        preconditionFailure("저장 실패가 누락됨")
    } catch WorkspaceStoreError.sqlite {}
    precondition(status.imagePosition == .imageLeading && status.title.contains("다시 시도"))
    precondition(tabs[original]?.toolTip?.contains("저장 실패") == true)
    precondition(tabs[otherTab]?.toolTip?.contains("저장 실패") == false)
    try store.db.execute("DROP TRIGGER reject_save")
    status.performClick(nil)
    precondition(owner.saves.failures.isEmpty && status.imagePosition == .imageOnly)
    precondition(!owner.current!.dirty && tabs.values.allSatisfy { $0.toolTip?.contains("저장 실패") == false })
    print("공유 문서의 두 창에 저장 지연 표시, 문서별 실패 표시와 하단 재시도 통과")
}
