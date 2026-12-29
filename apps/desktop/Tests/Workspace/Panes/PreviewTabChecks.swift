import AppKit

@MainActor
func checkPreviewTabs() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let a = try store.create(.document, name: "A", parent: nil)
    let b = try store.create(.document, name: "B", parent: nil)
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의")]),
                WorkspaceRow(depth: 1, content: [.init(type: .text, text: "안건")])]
    let c = try store.create(.document, name: "C", parent: nil, rows: rows)
    let d = try store.create(.document, name: "D", parent: nil)
    let e = try store.create(.document, name: "E", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    owner.window?.setContentSize(NSSize(width: 1200, height: 780))
    owner.window?.contentView?.layoutSubtreeIfNeeded()

    // A remains open even when the tab being reused is in the background.
    owner.performAction(.open, a)
    let first = owner.paneLayout.activeTab!
    let original = owner.editor!
    owner.performAction(.keepOpen, a)
    owner.performAction(.open, b)
    let preview = owner.paneLayout.activeTab!
    precondition(owner.paneLayout.tabs.count == 2 && owner.paneLayout.previewTabID == preview.id)
    let beforeFind = owner.paneLayout
    var snapshot = FindSnapshot()
    snapshot.append(rows[0], in: store.id, document: c.id, path: c.name)
    let match = FindMatcher.search(snapshot.items, query: "회의", options: FindOptions(), limit: 1).hits[0]
    owner.quickMove(nil)
    owner.previewFindHit(match)
    let temporary = owner.paneLayout.activeTab!.id
    precondition(owner.currentID == c.id && owner.finding.tabs?.temporary == temporary)
    precondition(owner.paneLayout.previewTabID == preview.id && owner.panes.contents[preview.id] != nil)
    owner.panel.cancel()
    precondition(owner.paneLayout == beforeFind && owner.panes.contents[temporary] == nil)
    precondition(owner.currentID == b.id && owner.panes.session(for: c.id) == nil)
    owner.performAction(.open, a)
    precondition(owner.editor === original && owner.paneLayout.previewTabID == preview.id)
    owner.performAction(.open, c)
    let currentPreview = owner.paneLayout.activeTab!
    precondition(owner.paneLayout.tabs == [first, currentPreview] && owner.currentID == c.id)
    precondition(currentPreview != preview && owner.panes.contents[preview.id] == nil)
    precondition(owner.panes.session(for: b.id) == nil && owner.panes.contents[first.id]?.editor === original)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.collapseRow(nil)
    editor.expandCompletely(nil)
    editor.focus(on: 1)
    precondition(owner.paneLayout.previewTabID == currentPreview.id)
    editor.goHome(nil)
    editor.changeStyle(.checked, at: 0)
    precondition(owner.paneLayout.previewTabID == nil && owner.paneLayout.activeTab == currentPreview)
    checkCompletedRowsCommand(owner)
    editor.undo(nil)
    try owner.saveCurrent()
    precondition(owner.paneLayout.previewTabID == nil)

    // Confirming marked text while switching must keep the edited tab.
    let here = NSRange(location: NSNotFound, length: 0)
    owner.performAction(.open, d)
    let composing = owner.editor!
    composing.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(owner.paneLayout.previewTabID != nil)
    owner.performAction(.open, a)
    precondition(owner.paneLayout.previewTabID == nil && composing.string == "값" && !composing.hasMarkedText())
    owner.performAction(.open, e)
    let last = owner.paneLayout.activeTab!.id
    owner.editor!.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.performAction(.open, b)
    precondition(owner.panes.contents[last]?.editor.string == "한" && owner.currentID == b.id)
    precondition(owner.paneLayout.tabs.count == 5 && owner.paneLayout.previewTabID == owner.paneLayout.activeTab?.id)

    let remote = try store.load(b.id)
    var updated = remote.rows
    updated[0].content = [.init(type: .text, text: "공유된 내용")]
    _ = try store.save(b.id, revision: remote.revision, rows: updated)
    try owner.refreshRemote([b.id])
    precondition(owner.editor?.string == "공유된 내용" && owner.paneLayout.previewTabID != nil)
    let originalPane = owner.paneLayout.activePane!
    let originalPreview = owner.paneLayout.previewTabID!
    let f = try store.create(.document, name: "F", parent: nil)
    let g = try store.create(.document, name: "G", parent: nil)
    try owner.refresh()
    try owner.openInPane(f.id, at: originalPane, direction: .right)
    let secondPane = owner.paneLayout.activePane!
    try owner.openSidebarDocument(g.id, keepOpen: false)
    let view = owner.editor
    precondition(owner.paneLayout.group(originalPane)?.previewTabID == originalPreview)
    precondition(owner.paneLayout.group(secondPane)?.previewTabID == owner.paneLayout.activeTab?.id)
    owner.performAction(.keepOpen, g)
    precondition(owner.editor === view && owner.paneLayout.tabs.count == 7 && owner.paneLayout.previewTabID == nil)
    owner.performAction(.open, b)
    precondition(owner.paneLayout.activePane == originalPane && owner.paneLayout.activeTab?.id == originalPreview)
    precondition(owner.paneLayout.group(secondPane)?.active == owner.panes.owner(of: g.id)?.tab)
    print("페인별 임시 탭 교체, 편집·조합 확정·더블 클릭으로 유지, 원격 수정 통과")
}

@MainActor
private func checkCompletedRowsCommand(_ owner: WorkspaceWindow) {
    let editor = owner.editor!
    let controls = owner.paneView.tiles[owner.paneLayout.activePane!]!.completedRows
    let item = WorkspaceMenuCommand.toggleCompleted.menuItem()
    precondition(owner.validateMenuItem(item) && item.title == "완료된 항목 숨기기")
    precondition(controls.toggle.toolTip == item.title && item.keyEquivalent.isEmpty)

    owner.importing = true
    precondition(!owner.validateMenuItem(item))
    owner.toggleCompletedRows(item)
    precondition(!editor.hidesCompletedRows)
    owner.importing = false

    precondition(owner.window?.makeFirstResponder(editor) == true)
    owner.toggleCompletedRows(item)
    precondition(owner.validateMenuItem(item) && item.title == "완료된 항목 보기")
    precondition(controls.toggle.toolTip == item.title && controls.showButton.title == item.title)
    precondition(controls.toggle.accessibilityLabel() == "완료된 항목 숨기기")
    precondition(controls.scopeIsEmpty && owner.window?.initialFirstResponder === controls.showButton)
    if controls.showButton.acceptsFirstResponder {
        precondition(owner.window?.firstResponder === controls.showButton)
    }
    controls.showButton.performClick(nil)
    precondition(!editor.hidesCompletedRows && owner.window?.firstResponder === editor)
    precondition(owner.validateMenuItem(item) && item.title == "완료된 항목 숨기기")
}
