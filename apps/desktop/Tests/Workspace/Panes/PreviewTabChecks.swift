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
    owner.performAction(.open, a)
    precondition(owner.editor === original && owner.paneLayout.previewTabID == preview.id)
    owner.performAction(.open, c)
    precondition(owner.paneLayout.tabs == [first, preview] && owner.currentID == c.id)
    precondition(owner.panes.session(for: b.id) == nil && owner.panes.contents[first.active]?.editor === original)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.collapseRow(nil)
    editor.expandCompletely(nil)
    editor.focus(on: 1)
    precondition(owner.paneLayout.previewTabID == preview.id)
    editor.goHome(nil)
    editor.changeStyle(.checked, at: 0)
    precondition(owner.paneLayout.previewTabID == nil && owner.paneLayout.activeTab == preview)
    editor.undo(nil)
    try owner.saveCurrent()
    precondition(owner.paneLayout.previewTabID == nil)

    // Confirming marked text while switching must keep the edited tab.
    let here = NSRange(location: NSNotFound, length: 0)
    owner.performAction(.open, d)
    let composing = owner.editor!
    composing.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(owner.paneLayout.previewPane != nil)
    owner.performAction(.open, a)
    precondition(owner.paneLayout.previewPane == nil && composing.string == "값" && !composing.hasMarkedText())
    owner.performAction(.open, e)
    let last = owner.paneLayout.activePane!
    owner.editor!.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.performAction(.open, b)
    precondition(owner.panes.contents[last]?.editor.string == "한" && owner.currentID == b.id)
    precondition(owner.paneLayout.tabs.count == 5 && owner.paneLayout.previewPane == owner.paneLayout.activePane)

    let remote = try store.load(b.id)
    var updated = remote.rows
    updated[0].content = [.init(type: .text, text: "공유된 내용")]
    _ = try store.save(b.id, revision: remote.revision, rows: updated)
    try owner.refreshRemote([b.id])
    precondition(owner.editor?.string == "공유된 내용" && owner.paneLayout.previewPane != nil)
    owner.performPaneAction(.split(owner.paneLayout.activePane!, .right))
    let split = owner.paneLayout.activeTab!
    precondition(split.panes.count == 2 && owner.paneLayout.previewPane == nil)
    let f = try store.create(.document, name: "F", parent: nil)
    try owner.openSidebarDocument(f.id, keepOpen: false)
    precondition(owner.paneLayout.tabs.count == 6 && owner.paneLayout.tabs.contains(split))
    let view = owner.editor
    owner.performAction(.keepOpen, f)
    precondition(owner.editor === view && owner.paneLayout.tabs.count == 6 && owner.paneLayout.previewPane == nil)
    owner.performAction(.open, b)
    precondition(owner.paneLayout.activeTab == split)
    print("임시 탭 재사용, 편집·조합 확정·분할·더블 클릭으로 유지, 원격 수정 통과")
}
