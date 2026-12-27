import AppKit

@MainActor
func checkPaneWindowTransfers() async throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory.appending(component: "내 공간.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let first = try store.create(.document, name: "기록", parent: nil)
    let second = try store.create(.document, name: "자료", parent: nil)
    let owner = WorkspaceWindow(store: store)
    owner.lease = try WorkspaceLease(url: store.url)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(CGSize(width: 1_240, height: 700))
    window.contentView?.layoutSubtreeIfNeeded()
    try owner.openDocument(first.id)
    let original = owner.paneLayout.activeTab!.id
    try owner.openPaneTab(second.id)
    let left = owner.paneLayout.activePane!
    let tab = owner.paneLayout.activeTab!.id
    owner.performPaneAction(.splitTab(tab, left, .right))
    let right = owner.paneLayout.activePane!
    precondition(right != left && owner.paneLayout.group(left)?.active == original)
    owner.performPaneAction(.zoom(right))
    precondition(owner.paneLayout.zoomed == right)
    let moved = owner.paneLayout.activeTab!
    let editor = owner.editor!
    let insertion = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("한글", selectedRange: NSRange(location: 2, length: 0), replacementRange: insertion)
    let drop = CGPoint(x: window.frame.maxX + 40, y: window.frame.midY)
    let child = owner.detachTab(moved.id, at: drop)!
    precondition(child.lease === owner.lease && child.paneLayout.activeTab == moved)
    precondition(child.editor === editor && editor.string == "한글" && !editor.hasMarkedText())
    precondition(editor.window === child.window && child.window?.firstResponder === editor)
    precondition(owner.paneLayout.activeTab?.id == original && owner.editor?.window === window)
    precondition(owner.paneLayout.groups.count == 1 && owner.paneLayout.zoomed == nil)
    precondition(child.paneLayout.groups.count == 1 && child.paneLayout.zoomed == nil)
    try owner.openPaneTab(second.id)
    precondition(child.editor === editor && owner.paneLayout.tabIDs == [original])
    precondition(child.detachTab(moved.id, at: drop) === child && owner.paneWindows.count == 2)
    precondition(!child.transferTab(moved.id, to: owner, at: 2))
    owner.importing = true
    precondition(!child.transferTab(moved.id, to: owner, at: 0))
    owner.importing = false
    precondition(child.paneLayout.activeTab == moved)
    let selection = editor.selectedRange()
    try owner.saveForClose()
    let restored = WorkspaceWindow(store: store)
    try restored.start()
    precondition(restored.paneLayout.tabs.last == moved)
    precondition(!child.canTransferTab(to: restored))
    restored.close()
    precondition(child.transferTab(moved.id, to: owner, at: 0))
    precondition(owner.paneLayout.tabs.first == moved && owner.editor === editor)
    precondition(editor.window === window && editor.selectedRange() == selection && owner.currentID == second.id)
    precondition(owner.paneWindows.count == 1 && owner.panes.contents.count == 2)
    try checkSplitCreationAndTransfer(owner, pane: left, tab: moved.id, point: drop)
    try await checkTransferDuringSave(owner, tab: original, point: drop)
    try checkDetachedWorkspaceChange(owner, tab: original, point: drop, directory: directory)
    print("확대한 패널에서 탭 분리, 문서당 한 탭과 한글 조합, 잘못된 이동 거절, 재시작 복원과 공간 전환 통과")
}

@MainActor
private func checkSplitCreationAndTransfer(_ owner: WorkspaceWindow, pane: UUID, tab: UUID, point: CGPoint) throws {
    let initial = owner.paneLayout
    let target = PaneSplit(pane: pane, direction: .right)
    owner.editEntryName(.document(nil), split: target)
    owner.sidebar.editing!.cancel()
    precondition(owner.paneLayout == initial)
    owner.editEntryName(.document(nil), split: target)
    let draft = owner.sidebar.editing!
    draft.field.stringValue = "새 비교 문서"
    draft.submit()
    let right = owner.paneLayout.activePane!
    let created = owner.paneLayout.activeTab!.id
    precondition(right != pane && owner.paneLayout.group(pane)?.active == tab)
    let detached = owner.detachTab(tab, at: point)!
    let editor = detached.editor!
    precondition(!detached.transferTab(tab, to: owner, at: 0, in: UUID()))
    precondition(detached.transferTab(tab, to: owner, at: 0, in: pane))
    precondition(owner.editor === editor && owner.paneLayout.activePane == pane)
    precondition(owner.paneLayout.group(right)?.active == created)
    owner.performPaneAction(.close(right))
    precondition(owner.paneLayout == initial && owner.panes.contents[created] == nil)
}

@MainActor
private func checkTransferDuringSave(_ owner: WorkspaceWindow, tab: UUID, point: CGPoint) async throws {
    let session = owner.current!
    let store = owner.store
    owner.editor?.insertText(" 입력", replacementRange: NSRange(location: NSNotFound, length: 0))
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
    let detached = owner.detachTab(tab, at: point)!
    precondition(owner.current === session && store.hasPendingWrite)
    precondition(detached.transferTab(tab, to: owner, at: 1) && store.hasPendingWrite)
    gate.resume()
    await commit.finished()
    try session.finish(commit, in: store)
}

@MainActor
private func checkDetachedWorkspaceChange(_ owner: WorkspaceWindow, tab: UUID, point: CGPoint,
                                          directory: URL) throws {
    let other = try WorkspaceStore(url: directory.appending(component: "다른 공간.r6workspace"), create: true)
    defer { clearNavigationHistory(other) }
    let entry = try other.create(.document, name: "새 공간 문서", parent: nil)
    let next = OpenWorkspace(store: other, lease: try WorkspaceLease(url: other.url),
                             binding: SyncBinding(server: AppChannel.dev.server, workspace: other.id))
    let detached = owner.detachTab(tab, at: point)!
    defer { detached.close() }
    let editor = detached.editor!
    try owner.changeWorkspace(to: next, entry: entry, name: other.name, leaving: {
        preconditionFailure("분리한 창의 동기화를 끊으면 안 됩니다.")
    }, configure: {})
    precondition(owner.currentID == entry.id && owner.paneWindows.count == 1)
    precondition(detached.editor === editor && detached.panes.primary === detached)
    precondition(detached.lease != nil && !detached.canTransferTab(to: owner))
    precondition(detached.panes.contents.count == 1 && owner.panes.contents.count == 1)
}
