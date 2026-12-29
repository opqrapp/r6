import AppKit

@MainActor
func checkWorkspacePanes() async throws {
    checkPaneLayout()
    try checkSameDocumentSplit()
    try checkPreviewTabs()
    try await checkTabDocumentGestures()
    try await checkPublicationReview()
    try checkPaneViews()
    try checkPaneBreadcrumbs()
    try checkPaneTabLabels()
    try checkPaneTabWheel()
    try checkPaneTabDragging()
    try await checkPaneWindowTransfers()
    try checkPaneWindowSync()
    try await checkWindowPaneSessions()
    try checkMixedWorkspaceAccess()
    try await checkMixedPaneSaving()
    try await checkMixedPaneComments()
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
    try owner.openInPane(second.id, at: a, direction: .right)
    let b = owner.paneLayout.activePane!
    let other = owner.editor!
    let secondTab = owner.paneLayout.activeTab!.id
    precondition(a != b && other !== left && left.string == "회의 중" && !left.hasMarkedText())
    precondition(owner.panes.sessions.count == 2 && other.string.isEmpty)
    precondition(window.firstResponder === other && owner.panes.contents[mainTab]?.session.dirty == true)
    owner.performPaneAction(.move(b, a, nil))
    owner.performPaneAction(.activate(a))
    precondition(owner.editor === left && window.firstResponder === left)
    owner.performPaneAction(.back)
    precondition(owner.editor === other)
    owner.performPaneAction(.forward)
    precondition(owner.editor === left)
    try await checkPaneDuringWrite(owner, writing: a, editing: b)
    precondition(owner.editor === other && owner.current!.dirty)
    try owner.openPaneTab(third.id)
    let thirdTab = owner.paneLayout.activeTab!.id
    let thirdView = owner.editor!
    let tree = owner.paneLayout.tree
    precondition(owner.paneLayout.activePane == b && owner.paneLayout.groups.count == 2)
    owner.performPaneAction(.nextTab(true))
    precondition(owner.editor === other && owner.paneLayout.group(a)?.active == mainTab)
    owner.performPaneAction(.nextTab(false))
    precondition(owner.editor === thirdView && owner.paneLayout.tree == tree)
    thirdView.setMarkedText("글", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.performPaneAction(.splitTab(thirdTab, b, .down))
    precondition(!thirdView.hasMarkedText() && thirdView.string == "글" && window.firstResponder === thirdView)
    let c = owner.paneLayout.activePane!
    precondition(c != b && owner.panes.contents.count == 3)
    let split = owner.paneLayout
    owner.performPaneAction(.zoom(b))
    precondition(owner.editor === other && owner.paneView.tiles[c]?.isHidden == true)
    owner.performPaneAction(.activate(c))
    precondition(owner.paneLayout == split && owner.paneView.tiles[c]?.isHidden == false)
    precondition(owner.editor === thirdView && window.firstResponder === thirdView)
    owner.performPaneAction(.zoom(c))
    try owner.openPaneTab(first.id)
    precondition(owner.paneLayout.activeTab?.id == mainTab && owner.editor === left)
    precondition(owner.paneLayout.zoomed == nil && owner.panes.contents.count == 3)
    owner.performPaneAction(.close(c))
    precondition(owner.panes.contents[thirdTab] == nil && owner.paneLayout.groups.count == 2)
    owner.performPaneAction(.reopen)
    precondition(owner.paneLayout.activePane == c && owner.currentID == third.id)
    owner.performPaneAction(.moveTab(thirdTab, b, nil))
    precondition(owner.paneLayout.groups.count == 2 && owner.paneLayout.activePane == b)
    precondition(owner.paneLayout.group(b)?.tabs.map(\.id) == [secondTab, thirdTab])
    owner.performPaneAction(.closeTab(thirdTab))
    precondition(owner.paneLayout.tabs.count == 2 && owner.editor === other)
    owner.performPaneAction(.reopen)
    precondition(owner.paneLayout.tabs.count == 3 && owner.panes.contents.count == 3)
    owner.performPaneAction(.selectTab(secondTab))
    other.setSelectedRange(NSRange(location: 1, length: 0))
    owner.performPaneAction(.selectTab(thirdTab))
    precondition(owner.panes.contents[secondTab]?.session.dirty == true)
    try owner.saveForClose()
    precondition(!window.isDocumentEdited)
    let saved = try store.load(second.id)
    precondition(saved.rows[0].content.first?.text == "예약")
    let restored = WorkspaceWindow(store: store)
    defer { restored.window?.close() }
    try restored.start()
    restored.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(restored.paneLayout == owner.paneLayout)
    precondition(restored.currentID == third.id && restored.panes.sessions.count == 3)
    restored.activateTab(secondTab)
    precondition(restored.editor?.selectedRange().location == 1)
    precondition(restored.panes.contents[mainTab]?.session.editors.count == 1)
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
    precondition(initial.previewTabID == initial.activeTab?.id && owner.currentID == first.id)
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
    let replacement = replaced.paneLayout.previewTabID!
    precondition(replacement != preview && replaced.paneLayout.tabIDs == [kept, replacement])
    precondition(replaced.paneLayout.previewTabID == replaced.paneLayout.activeTab?.id)
    replaced.performPaneAction(.closeTab(replacement))
    precondition(replaced.currentID == first.id && replaced.paneLayout.previewTabID == nil)
    try replaced.reopenPanes()
    precondition(replaced.currentID == third.id && replaced.paneLayout.previewTabID == nil)
}

@MainActor
private func checkPaneDuringWrite(_ owner: WorkspaceWindow, writing a: UUID, editing b: UUID) async throws {
    let store = owner.store
    let session = owner.panes.contents[owner.paneLayout.group(a)!.active]!.session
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
    owner.space.recordRevision(session)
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
    let tab = owner.paneLayout.group(a)!.active
    let prior = left.selectedRange()
    owner.performPaneAction(.zoom(b))
    let zoomed = owner.paneLayout
    let selection = NSRange(location: 0, length: 2)
    right.setSelectedRange(selection)
    owner.quickMove(nil)
    owner.previewFindHit(hit)
    precondition(owner.paneLayout.activePane == a && owner.paneLayout.activeTab?.id == tab)
    precondition(owner.paneLayout.zoomed == nil && owner.editor === left && left.selectedRange() == prior)
    precondition(left.findRanges == [NSRange(location: 0, length: 2)])
    precondition(window.firstResponder === owner.panel.search.input)
    owner.panel.cancel()
    precondition(owner.paneLayout == zoomed && owner.editor === right && right.selectedRange() == selection)
    precondition(window.firstResponder === right && left.findRanges.isEmpty)
    owner.performPaneAction(.zoom(b))
    let found = try owner.revealFindHit(hit)
    precondition(found && owner.paneLayout.activePane == a && owner.editor === left)
    precondition(!left.findRanges.isEmpty && owner.paneLayout.tabs.count == 2)
    precondition(owner.panes.contents[owner.paneLayout.group(b)!.active]?.editor === right)
    try owner.saveAll()
    for doc in docs.dropFirst() { try owner.openPaneTab(doc.id) }
    precondition(owner.panes.sessions.count == 10 && owner.panes.contents[tab]?.editor === left)

    // A hidden tab must receive a new revision without taking keyboard focus.
    owner.activatePane(a)
    try owner.openInPane(docs[9].id, at: a)
    let active = owner.editor!
    let remote = try store.load(docs[0].id)
    var rows = remote.rows
    rows[0].content = [.init(type: .text, text: "결정 수정")]
    _ = try store.save(docs[0].id, revision: remote.revision, rows: rows)
    try owner.refreshRemote([docs[0].id])
    precondition(owner.editor === active && owner.window?.firstResponder === active)
    let views = owner.panes.contents[tab]!.session.editors
    precondition(views.count == 1 && views.allSatisfy { $0.string == "결정 수정" })
    try owner.openDocument(docs[0].id)
    precondition(owner.editor?.string == "결정 수정")
    let destination = owner.panes.session(for: docs[1].id)!
    let target = owner.entries.first { $0.id == docs[1].id }!
    try owner.transferBranch(to: target, copy: true)
    precondition(owner.currentID == target.id && owner.current !== destination)
    precondition(owner.editor?.string == "후속 작업\n결정 수정")
    precondition(owner.panes.contents[tab]?.session.editors.count == 1)
    print("패널별 찾기, 숨겨진 탭의 원격 수정, 열린 문서 10개 유지와 가지 복사 통과")
}
