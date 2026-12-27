import AppKit

@MainActor
func checkWindowPaneSessions() async throws {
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
