import AppKit

@MainActor
func checkSameDocumentSplit() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? files.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let rows = (0..<120).map { index in
        WorkspaceRow(depth: index == 1 ? 1 : 0, content: [.init(type: .text, text: "항목 \(index)")])
    }
    let note = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    defer { owner.close() }
    let window = owner.window!
    window.setContentSize(CGSize(width: 1200, height: 800))
    window.contentView?.layoutSubtreeIfNeeded()
    let session = owner.current!
    let first = owner.paneLayout.activePane!
    let original = owner.paneLayout.activeTab!.id
    let left = owner.editor!
    left.allowsMotion = false
    precondition(owner.paneLayout.previewTabID == original)

    let menu = NSMenu()
    menu.installPaneCommands()
    let split = menu.indexOfItem(withTitle: "오른쪽으로 분할")
    precondition(split >= 0 && menu.items[split].target == nil)
    menu.items[split].target = owner

    // Reject a split before promoting a preview or creating another editor.
    let bounds = owner.paneView.frame
    owner.paneView.setFrameSize(PaneLayout.minimumSize)
    menu.performActionForItem(at: split)
    precondition(owner.paneLayout.previewTabID == original && session.editors.count == 1)
    precondition(window.subtitle.contains("패널을 나눌 공간"))
    owner.paneView.frame = bounds
    left.fold(true, at: 0)
    let selected = NSRange(location: left.lines[50].start, length: 2)
    left.setSelectedRange(selected)
    left.scrollRangeToVisible(selected)
    let position = left.visibleRect.minY
    precondition(position > 0)
    menu.performActionForItem(at: split)
    let second = owner.paneLayout.activePane!
    let copy = owner.paneLayout.activeTab!.id
    let right = owner.editor!
    right.allowsMotion = false
    precondition(second != first && original != copy && left !== right && owner.current === session)
    precondition(owner.paneLayout.groups.allSatisfy { $0.previewTabID == nil && $0.tabs.count == 1 })
    precondition(owner.panes.sessions.count == 1 && owner.panes.contents.count == 2 && !session.dirty)
    precondition(left.window === window && right.window === window && window.firstResponder === right)
    precondition(left.selectedRange() == selected && right.selectedRange() == NSRange(location: NSMaxRange(selected), length: 0))
    precondition(left.visibility.folded == right.visibility.folded && !right.visibility.folded.isEmpty)
    precondition(abs(right.visibleRect.minY - position) < 2 && abs(left.visibleRect.minY - position) < 2)
    right.scroll(.zero)
    precondition(right.visibleRect.minY == 0 && left.visibleRect.minY > 0)

    let here = NSRange(location: NSNotFound, length: 0)
    right.focus(on: 2)
    right.insertText("수정 ", replacementRange: here)
    precondition(left.string.contains("수정 항목 2") && right.string == "수정 항목 2")
    precondition(left.focusID == nil && left.selectedRange().length == selected.length)
    owner.activatePane(first)
    left.undo(nil)
    precondition(right.string == "항목 2" && !left.string.contains("수정"))
    left.redo(nil)
    precondition(right.string == "수정 항목 2" && session.editor === left)
    try owner.openPaneTab(note.id)
    precondition(owner.editor === left && owner.paneLayout.tabIDs == [original, copy])

    // A background pane's split button must copy that pane, including its branch.
    let other = try store.create(.document, name: "일정", parent: nil)
    try owner.refresh()
    try owner.openSidebarDocument(other.id, keepOpen: false)
    let preview = owner.paneLayout.activeTab!.id
    precondition(owner.paneLayout.activePane == first && owner.paneLayout.previewTabID == preview)
    let buttons = owner.paneView.tiles[second]!.tabBar.subviews.compactMap { $0 as? PaneButton }
    buttons.first { $0.toolTip == "아래로 분할" }!.performClick(nil)
    let third = owner.paneLayout.activeTab!.id
    precondition(owner.current === session && owner.editor !== right && owner.editor?.focusID == right.focusID)
    precondition(owner.paneLayout.group(first)?.active == preview && session.editors.count == 3)
    precondition(owner.paneLayout.group(first)?.previewTabID == preview && window.firstResponder === owner.editor)
    let staleMenu = owner.paneView.moreMenu()
    owner.performPaneAction(.closeTab(third))
    let afterClose = owner.paneLayout
    staleMenu.performActionForItem(at: staleMenu.indexOfItem(withTitle: "아래로 분할"))
    precondition(owner.paneLayout == afterClose && session.editors.count == 2)
    owner.activatePane(first)
    try owner.openSidebarDocument(note.id, keepOpen: true)
    precondition(owner.editor === left && owner.paneLayout.group(second)?.active == copy)
    precondition(owner.paneLayout.tabIDs == [original, preview, copy])

    left.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.performPaneAction(.split(first, .down))
    let fresh = owner.editor!
    precondition(!left.hasMarkedText() && fresh.string == left.string && fresh.string.contains("값"))
    fresh.insertText("새", replacementRange: here)
    owner.performPaneAction(.close(owner.paneLayout.activePane!))
    precondition(owner.editor === left && session.dirty && session.editors.count == 2)
    precondition(owner.panes.cached(note.id, in: store) == nil && left.string.contains("값새"))
    try owner.saveAll()
    let saved = try store.load(note.id)
    precondition(saved.rows.count == rows.count && saved.rows[2].content.first?.text == "수정 항목 2")
    precondition(!session.dirty && owner.panes.sessions.count == 2)
    print("같은 문서 즉시 분할, 임시 탭 유지, 읽던 위치와 독립 편집, 실행 취소·한글 조합·저장 통과")
}
