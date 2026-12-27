import AppKit

@MainActor
func checkWorkspacePanes() async throws {
    checkPaneLayout()
    try checkPreviewTabs()
    try checkPaneViews()
    try checkPaneBreadcrumbs()
    try checkPaneTabLabels()
    try checkPaneTabDragging()
    try await checkPaneWindowTransfers()
    try checkPaneWindowSync()
    try await checkWindowPaneSessions()
    try checkPaneEditing()
    try await checkPaneDocuments()
    try checkPreviewRestoration()
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let first = try store.create(.document, name: "회의록", parent: nil)
    let second = try store.create(.document, name: "후속 작업", parent: nil)
    let third = try store.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(NSSize(width: 1_200, height: 800))
    window.contentView?.layoutSubtreeIfNeeded()
    try owner.openDocument(first.id)
    let a = owner.paneLayout.activePane!
    let mainTab = owner.paneLayout.activeTab!.id
    let left = owner.editor!
    let here = NSRange(location: NSNotFound, length: 0)
    left.insertText("회의 ", replacementRange: here)
    left.setMarkedText("중", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.performPaneAction(.split(a, .right))
    let b = owner.paneLayout.activePane!
    let right = owner.editor!
    precondition(a != b && right !== left && right.string == "회의 중")
    precondition(owner.panes.sessions.count == 1 && right.outline === left.outline)
    precondition(window.firstResponder === right && owner.current!.dirty)
    right.setSelectedRange(NSRange(location: 0, length: 0))
    right.insertText("오늘 ", replacementRange: here)
    precondition(left.string == "오늘 회의 중")
    owner.performPaneAction(.move(b, a, nil))
    owner.performPaneAction(.activate(a))
    precondition(owner.editor === left && window.firstResponder === left)
    owner.performPaneAction(.back)
    precondition(owner.editor === right)
    owner.performPaneAction(.forward)
    precondition(owner.editor === left)

    try owner.openInPane(second.id, at: b)
    let other = owner.editor!
    precondition(other !== left && other !== right && owner.panes.sessions.count == 2)
    precondition(owner.panes.contents[a]?.session.dirty == true)
    try await checkPaneDuringWrite(owner, writing: a, editing: b)
    precondition(owner.editor === other && owner.current!.dirty)
    try owner.openInPane(third.id, at: b, direction: .down)
    let c = owner.paneLayout.activePane!
    let thirdView = owner.editor!
    precondition(c != b && owner.panes.contents.count == 3)
    let split = owner.paneLayout
    owner.performPaneAction(.zoom(b))
    precondition(owner.editor === other && owner.paneView.tiles[c]?.isHidden == true)
    owner.performPaneAction(.activate(c))
    precondition(owner.paneLayout == split && owner.paneView.tiles[c]?.isHidden == false)
    precondition(owner.editor === thirdView && window.firstResponder === thirdView)
    owner.performPaneAction(.zoom(c))
    try owner.openPaneTab(first.id)
    let tab = owner.paneLayout.activeTab!.id
    precondition(tab != mainTab && owner.editor !== left)
    owner.performPaneAction(.selectTab(mainTab))
    precondition(owner.paneLayout.activeTab?.zoomed == c && owner.editor === thirdView)
    owner.performPaneAction(.zoom(c))
    owner.performPaneAction(.send(c, tab))
    precondition(owner.paneLayout.activeTab?.id == mainTab)
    owner.performPaneAction(.selectTab(tab))
    precondition(owner.editor === thirdView && window.firstResponder === thirdView)
    owner.performPaneAction(.close(c))
    precondition(owner.panes.contents[c] == nil)
    owner.performPaneAction(.reopen)
    precondition(owner.paneLayout.activePane == c && owner.currentID == third.id)
    owner.performPaneAction(.closeTab(tab))
    precondition(owner.paneLayout.tabs.count == 1 && owner.panes.contents.count == 2)
    owner.performPaneAction(.reopen)
    precondition(owner.paneLayout.tabs.count == 2 && owner.panes.contents.count == 4)
    owner.performPaneAction(.activate(b))
    other.setSelectedRange(NSRange(location: 1, length: 0))
    try owner.saveForClose()
    precondition(!window.isDocumentEdited)
    let saved = try store.load(second.id)
    precondition(saved.rows[0].content.first?.text == "예약")
    let restored = WorkspaceWindow(store: store)
    defer { restored.window?.close() }
    try restored.start()
    restored.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(restored.paneLayout == owner.paneLayout)
    precondition(restored.currentID == second.id && restored.panes.sessions.count == 3)
    precondition(restored.editor?.selectedRange().location == 1)
    precondition(restored.panes.contents[a]?.session.editors.count == 2)
    print("탭과 패널 분할·이동·전환·닫기 복구·저장 대기 중 입력·창 재개 통과")
}

@MainActor
private func checkPreviewRestoration() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let first = try store.create(.document, name: "원본", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let initial = owner.paneLayout
    precondition(initial.previewPane == initial.activePane && owner.currentID == first.id)
    try owner.saveForClose()
    owner.close()

    let reopened = WorkspaceWindow(store: store)
    try reopened.start()
    precondition(reopened.paneLayout == initial)
    let kept = initial.activeTab!.id
    reopened.keepTab(kept)
    try reopened.saveForClose()
    reopened.close()

    func restore(requesting entry: WorkspaceEntry) throws -> WorkspaceWindow {
        let window = WorkspaceWindow(store: store)
        try window.refresh()
        let requested = try window.document(entry.id, in: store, entries: window.entries)
        precondition(window.restorePaneArchive(requested: requested) && window.currentID == entry.id)
        return window
    }

    let second = try store.create(.document, name: "둘째", parent: nil)
    let third = try store.create(.document, name: "셋째", parent: nil)
    let added = try restore(requesting: second)
    let preview = added.paneLayout.previewTabID!
    precondition(added.paneLayout.tabs.count == 2 && added.paneLayout.activeTab?.id == preview)
    added.performPaneAction(.selectTab(kept))
    try added.saveForClose()
    added.close()

    let replaced = try restore(requesting: third)
    defer { replaced.close() }
    precondition(replaced.paneLayout.tabs.map(\.id) == [kept, preview])
    precondition(replaced.paneLayout.previewPane == replaced.paneLayout.activePane)
    replaced.performPaneAction(.closeTab(preview))
    precondition(replaced.currentID == first.id && replaced.paneLayout.previewPane == nil)
    try replaced.reopenPanes()
    precondition(replaced.currentID == third.id && replaced.paneLayout.previewPane == nil)
}

@MainActor
private func checkPaneDuringWrite(_ owner: WorkspaceWindow, writing a: UUID, editing b: UUID) async throws {
    let store = owner.store
    let session = owner.panes.contents[a]!.session
    owner.saves.cancel(session.id)
    let prepared = try await session.beginAutosave()?.prepare()
    let gate = CommitGate()
    store.beforeAutosaveCommit = { gate.pause() }
    defer {
        gate.resume()
        store.beforeAutosaveCommit = nil
    }
    let commit = try session.submit(to: store, prepared: prepared)
    await gate.waitForWriter()
    precondition(store.hasPendingWrite)
    owner.performPaneAction(.activate(a))
    owner.performPaneAction(.move(b, a, nil))
    owner.performPaneAction(.activate(b))
    let editor = owner.editor!
    editor.insertText("예약", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(store.hasPendingWrite && editor.string == "예약")
    precondition(!owner.canApplyRemote([session.id]))
    gate.resume()
    await commit.finished()
    try session.finish(commit, in: store)
    owner.recordRevision(session)
}

@MainActor
private func checkPaneDocuments() async throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let docs = try (1...10).map { try store.create(.document, name: "문서 \($0)", parent: nil) }
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.contentView?.layoutSubtreeIfNeeded()
    try owner.openDocument(docs[0].id)
    let a = owner.paneLayout.activePane!
    let left = owner.editor!
    let here = NSRange(location: NSNotFound, length: 0)
    left.insertText("결정 사항", replacementRange: here)
    try owner.openInPane(docs[1].id, at: a, direction: .right)
    let b = owner.paneLayout.activePane!
    let right = owner.editor!
    right.insertText("후속 작업", replacementRange: here)
    var results = [FindItem]()
    owner.startFinding { items, _ in results = items }
    try await waitForFind { results.count >= 2 }
    owner.stopFinding()
    precondition(Set(results.map(\.text)).isSuperset(of: ["결정 사항", "후속 작업"]))
    let hit = FindMatcher.search(results, query: "결정", options: FindOptions(), limit: 1).hits[0]
    let prior = left.selectedRange()
    let found = try owner.revealFindHit(hit)
    precondition(found && owner.paneLayout.activePane == b && owner.editor !== left)
    precondition(left.selectedRange() == prior && left.findRanges.isEmpty)
    precondition(owner.panes.contents[a]?.editor === left && owner.editor?.outline === left.outline)
    try owner.saveAll()
    for doc in docs.dropFirst() { try owner.openPaneTab(doc.id) }
    precondition(owner.panes.sessions.count == 10 && owner.panes.contents[a]?.editor === left)

    // The inactive tab shows the same document twice. It must get a new revision
    // in both places, without diverting typing away from the last tab.
    let active = owner.editor!
    let remote = try store.load(docs[0].id)
    var rows = remote.rows
    rows[0].content = [.init(type: .text, text: "결정 수정")]
    _ = try store.save(docs[0].id, revision: remote.revision, rows: rows)
    try owner.refreshRemote([docs[0].id])
    precondition(owner.editor === active && owner.window?.firstResponder === active)
    let views = owner.panes.contents[a]!.session.editors
    precondition(views.count == 2 && views.allSatisfy { $0.string == "결정 수정" })
    try owner.openDocument(docs[0].id)
    precondition(owner.editor?.string == "결정 수정")
    let destination = owner.panes.session(for: docs[1].id)!
    let target = owner.entries.first { $0.id == docs[1].id }!
    try owner.transferBranch(to: target, copy: true)
    precondition(owner.currentID == target.id && owner.current !== destination)
    precondition(owner.editor?.string == "후속 작업\n결정 수정")
    precondition(owner.panes.contents[a]?.session.editors.count == 2)
    print("패널별 찾기, 숨겨진 탭의 원격 수정, 열린 문서 10개 유지와 가지 복사 통과")
}
