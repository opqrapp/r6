import AppKit

@MainActor
func checkWindowPaneSessions() async throws {
    try checkSplitSessionRestoration()
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let note = try store.create(.document, name: "회의록", parent: nil)
    let other = try store.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    defer { owner.window?.close() }
    try owner.openDocument(other.id)
    let original = owner.editor!
    let originalTab = owner.paneLayout.activeTab!.id
    try owner.openPaneTab(note.id)
    let second = owner.editor!
    let tab = owner.paneLayout.activeTab!.id
    let here = NSRange(location: NSNotFound, length: 0)
    second.insertText("초안", replacementRange: here)
    let session = owner.current!
    let point = CGPoint(x: 250, y: 450)
    guard let detached = owner.detachTab(tab, at: point) else { preconditionFailure("탭 분리 실패") }
    precondition(owner.editor === original && detached.editor === second && session.dirty)
    precondition(owner.currentID == other.id && detached.current === session && session.editors.count == 1)
    try owner.openDocument(note.id)
    try owner.openPaneTab(note.id)
    precondition(owner.editor === original && detached.editor === second && owner.panes.contents.count == 2)
    precondition(owner.panes.owner(of: note.id)?.window === detached)
    precondition(owner.window?.isDocumentEdited == false && detached.window?.isDocumentEdited == true)
    second.undo(nil)
    precondition(original.string.isEmpty && second.string.isEmpty)
    second.redo(nil)
    precondition(original.string.isEmpty && second.string == "초안")
    precondition(!owner.canApplyRemote([note.id]))
    try detached.saveCurrent()
    precondition(!session.dirty && owner.window?.isDocumentEdited == false && detached.window?.isDocumentEdited == false)

    // A remote reload belongs to the one window displaying this document.
    let stored = try store.load(note.id)
    var rows = stored.rows
    rows[0].content = [.init(type: .text, text: "회의")]
    _ = try store.save(note.id, revision: stored.revision, rows: rows)
    try owner.refreshRemote([note.id])
    precondition(owner.editor === original && detached.current !== session)
    precondition(owner.editor?.window === owner.window && detached.editor?.window === detached.window)
    precondition(owner.editor?.string == "" && detached.editor?.string == "회의")

    try detached.openPaneTab(other.id)
    precondition(owner.paneLayout.activeTab?.id == originalTab && detached.paneLayout.activeTab?.id == tab)
    precondition(owner.panes.owner(of: other.id)?.window === owner)
    owner.performPaneAction(.back)
    precondition(owner.paneLayout.activeTab?.id == originalTab)
    let moved = detached.editor!
    moved.setSelectedRange(NSRange(location: 0, length: 0))
    moved.insertText("마감", replacementRange: here)
    precondition(owner.window?.isDocumentEdited == false && detached.window?.isDocumentEdited == true)
    precondition(!owner.canApplyRemote([note.id]))
    let save = detached.saves.tasks[note.id]!
    precondition(detached.transferTab(tab, to: owner, at: 0))
    precondition(owner.editor === moved && owner.paneWindows.count == 1)
    await save.value
    precondition(owner.saves.tasks[note.id] == nil && owner.current?.dirty == false)
    let saved = try store.load(note.id)
    precondition(saved.rows[0].content.first?.text == "마감회의")
    print("분리된 창에서 기존 탭 선택, 편집·실행 취소, 원격 갱신과 창 병합 중 자동 저장 통과")
}

@MainActor
private func checkSplitSessionRestoration() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의")]),
                WorkspaceRow(depth: 0, content: [.init(type: .text, text: "후속")])]
    let note = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    let other = try store.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    owner.window?.setContentSize(NSSize(width: 1_200, height: 800))
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    try owner.openPaneTab(other.id)
    let otherTab = owner.paneLayout.activeTab!.id
    try owner.openPaneTab(note.id)
    let left = owner.paneLayout.activeTab!.id
    owner.editor!.setSelectedRange(NSRange(location: 1, length: 0))
    owner.performPaneAction(.split(owner.paneLayout.activePane!, .right))
    let right = owner.paneLayout.activeTab!.id
    precondition(left != right && owner.current?.editors.count == 2)
    owner.editor!.focus(on: 1)
    owner.editor!.setSelectedRange(NSRange(location: 2, length: 0))
    let layout = owner.paneLayout
    let originalGroup = layout.group(for: left)!
    let originalIndex = originalGroup.tabs.firstIndex { $0.id == left }!
    precondition(originalGroup.lastOpened == otherTab)

    // Reopening restores the tab at its old position and makes it the last opened in its pane.
    var reopenedLayout = layout
    precondition(reopenedLayout.closeTab(left))
    precondition(reopenedLayout.newTab(left, in: originalGroup.id, at: originalIndex))
    precondition(reopenedLayout.selectTab(right))
    let expectedLayout = reopenedLayout

    func checkPositions(in window: WorkspaceWindow) {
        precondition(window.paneLayout == expectedLayout && window.panes.sessions.count == 2)
        let first = window.panes.contents[left]!, second = window.panes.contents[right]!
        precondition(first.session === second.session && first.session.editors.count == 2)
        precondition(first.editor.string == "회의\n후속" && first.editor.selectedRange().location == 1)
        precondition(second.editor.string == "후속" && second.editor.selectedRange().location == 2)
        precondition(second.session.editor === second.editor)
    }

    owner.performPaneAction(.closeTab(right))
    owner.performPaneAction(.closeTab(left))
    precondition(owner.currentID == other.id && owner.panes.sessions.count == 1)
    try owner.reopenPanes()
    try owner.reopenPanes()
    precondition(owner.paneLayout.tabIDs == layout.tabIDs)
    precondition(owner.paneLayout.group(originalGroup.id)?.lastOpened == left)
    checkPositions(in: owner)
    try owner.saveForClose()
    owner.close()

    let restored = WorkspaceWindow(store: store)
    defer { restored.close() }
    try restored.start()
    checkPositions(in: restored)
    let detached = restored.detachTab(right, at: CGPoint(x: 250, y: 450))!
    defer { detached.close() }
    restored.activateTab(left)
    let previous = restored.current!
    precondition(previous.editor === restored.editor && previous === detached.current)
    let stored = try store.load(note.id)
    var updated = stored.rows
    updated[1].content = [.init(type: .text, text: "후속 작업")]
    _ = try store.save(note.id, revision: stored.revision, rows: updated)
    try restored.refreshRemote([note.id])
    precondition(restored.current !== previous && restored.current === detached.current)
    precondition(restored.current?.editor === restored.editor && restored.current?.editors.count == 2)
    precondition(restored.editor?.string == "회의\n후속 작업" && restored.editor?.selectedRange().location == 1)
    precondition(detached.editor?.string == "후속 작업" && detached.editor?.selectedRange().location == 2)
    print("같은 문서의 두 탭 재열기, 창 복원과 창별 읽던 위치를 유지한 원격 갱신 통과")

    try restored.openPaneTab(other.id)
    detached.activateTab(right)
    detached.editor!.insertText(" 추가", replacementRange: NSRange(location: NSNotFound, length: 0))
    let originalWindow = restored.window!, detachedWindow = detached.window!
    precondition(originalWindow.isDocumentEdited && detachedWindow.isDocumentEdited)
    restored.performPaneAction(.closeTab(left))
    precondition(restored.currentID == other.id && restored.paneLayout.tabs.count == 1)
    precondition(detached.current?.dirty == true)
    precondition(!originalWindow.isDocumentEdited && detachedWindow.isDocumentEdited)
    try detached.saveCurrent()
    precondition(!originalWindow.isDocumentEdited && !detachedWindow.isDocumentEdited)
    print("비활성 공유 탭을 닫은 뒤 분리된 창에만 미저장 표시 유지 통과")
}
