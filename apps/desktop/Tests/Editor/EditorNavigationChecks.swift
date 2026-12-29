import AppKit

@MainActor
func checkEditorNavigation() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                          styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: window.contentView!.bounds)
    editor.allowsMotion = false
    window.contentView = editor
    window.makeFirstResponder(editor)
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "상위")])
    let branch = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가지")])
    let leaf = WorkspaceRow(depth: 2, content: [.init(type: .text, text: "끝")])
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "별도")])
    let original = [parent, branch, leaf, other]
    var changes: [String?] = []
    var edits = 0
    editor.onFocusChange = { [weak editor] in changes.append(editor?.focusedWorkspaceRow?.id) }
    editor.onWorkspaceChange = { _ in edits += 1 }
    try editor.loadWorkspace(original)
    editor.collapseCompletely(nil)
    precondition(editor.string == "상위\n별도" && changes.isEmpty)

    try editor.navigate(to: branch.id)
    precondition(editor.string == "가지\n끝" && editor.focusedWorkspaceRow == branch)
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    precondition(editor.workspaceRowID == leaf.id)
    try editor.navigate(to: branch.id)
    precondition(editor.selectedRange().location == 0 && changes == [branch.id])
    do {
        try editor.navigate(to: UUID().uuidString)
        preconditionFailure("존재하지 않는 행으로 이동했습니다.")
    } catch is WorkspaceIssue {
        precondition(editor.focusedWorkspaceRow == branch && editor.workspaceRowID == branch.id)
    }

    try editor.navigate(to: other.id)
    precondition(editor.string == "별도")
    editor.goHome(nil)
    precondition(editor.string == "상위\n별도")
    try editor.navigate(to: leaf.id)
    editor.focusOutRow(nil)
    precondition(editor.string == "가지\n끝")
    editor.focusOutRow(nil)
    precondition(editor.string == "상위\n가지")
    editor.focusOutRow(nil)
    precondition(editor.string == "상위\n별도")
    precondition(changes == [branch.id, other.id, nil, leaf.id, branch.id, parent.id, nil])

    editor.expandCompletely(nil)
    precondition(editor.string == "상위\n가지\n끝\n별도")
    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    precondition(editor.workspaceRowID == leaf.id && editor.focusedWorkspaceRow == nil)
    let afterNavigation = try editor.workspaceRows()
    precondition(afterNavigation == original && edits == 0 && window.undoManager?.canUndo == false)

    changes.removeAll()
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    try editor.navigate(to: other.id)
    let committed = try editor.workspaceRows()
    precondition(!editor.hasMarkedText() && edits == 1 && committed[2].content.first?.text == "값끝")
    editor.undo(nil)
    let undone = try editor.workspaceRows()
    precondition(undone == original && changes == [other.id, nil])
    try editor.navigate(to: branch.id)
    editor.redo(nil)
    let redone = try editor.workspaceRows()
    precondition(redone == committed && changes == [other.id, nil, branch.id, nil])
    try checkAncestorNavigation(in: editor)
    try checkZoomHistory(in: editor)
    try checkCenteredRow()
    try checkScrollPastEnd()
    try checkPointerWhileScrolling()
    print("워크스페이스 가지 집중, 접힘 복원, 조합과 실행 취소 통과")
}

@MainActor
private func checkZoomHistory(in editor: OutlineEditor) throws {
    let path = ["출시", "검수", "공지문"].enumerated().map {
        WorkspaceRow(depth: $0.offset, content: [.init(type: .text, text: $0.element)])
    }
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "기타")])
    try editor.loadWorkspace(path + [other])
    let caret = NSRange(location: editor.lines[2].start + 2, length: 0)
    editor.setSelectedRange(caret)
    editor.focusInRow(nil)
    precondition(editor.focusedPath == path && editor.string == "공지문")
    let split = OutlineEditor(frame: editor.frame)
    split.openPane(from: editor)
    split.focusOutRow(nil)
    precondition(split.focusID == nil && split.selectedRange() == caret && editor.focusedPath == path)

    // A sibling inserted above the path changes every local ID but no workspace ID.
    let updated = OutlineEditor(frame: editor.frame)
    try updated.loadWorkspace([other] + path)
    updated.restoreAfterRefresh(from: editor, row: 3, selection: .init(updated.outline.rows[3].id, 0))
    updated.focusOutRow(nil)
    precondition(updated.focusID == nil && updated.workspaceRowID == path[2].id && updated.selection().start == 2)

    editor.focusInRow(nil)
    editor.focusOutRow(nil)
    precondition(editor.focusID == nil && editor.selectedRange() == caret)

    editor.focus(on: 0)
    editor.focus(on: 2)
    editor.focusOutRow(nil)
    precondition(editor.focusedWorkspaceRow == path[0] && editor.workspaceRowID == path[2].id)
    editor.focusOutRow(nil)
    precondition(editor.focusID == nil && editor.workspaceRowID == path[0].id)

    // Going up explicitly shortens the jump and replaces its return anchor.
    editor.setSelectedRange(caret)
    editor.focusInRow(nil)
    editor.focusParentRow(nil)
    precondition(editor.focusedWorkspaceRow == path[1] && editor.workspaceRowID == path[2].id)
    editor.focusOutRow(nil)
    precondition(editor.focusID == nil && editor.workspaceRowID == path[1].id)
    precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))
    editor.focus(on: 2)
    editor.returnToAncestor(path[1].id)
    editor.fold(true, at: 0)
    editor.focusOutRow(nil)
    precondition(editor.focusID == nil && editor.workspaceRowID == path[1].id)
    precondition(editor.string == "출시\n검수\n기타")
    editor.expandRow(nil)

    // An external visit to the same row must not inherit a previous jump.
    editor.focus(on: 2)
    try editor.navigate(to: path[2].id)
    editor.focusOutRow(nil)
    precondition(editor.focusedWorkspaceRow == path[1])
    editor.goHome(nil)
    precondition(editor.window?.undoManager?.canUndo == false)

    editor.setSelectedRange(editor.textRange(3...3))
    editor.focus(on: 2)
    editor.focusOutRow(nil)
    let start = NSRange(location: editor.lines[2].start, length: 0)
    precondition(editor.selectedRanges == [NSValue(range: start)])
    editor.setSelectedRange(caret)
    editor.focusInRow(nil)
    editor.insertText("긴급 ", replacementRange: NSRange(location: NSNotFound, length: 0))
    editor.focusOutRow(nil)
    precondition(editor.string == "출시\n검수\n긴급 공지문\n기타" && editor.selectedRange() == start)
}

@MainActor
private func checkAncestorNavigation(in editor: OutlineEditor) throws {
    let path = ["회의록", "결정", "담당자", "일정"].enumerated().map {
        WorkspaceRow(depth: $0.offset, content: [.init(type: .text, text: $0.element)])
    }
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "결정")])
    try editor.loadWorkspace(path + [other])
    precondition(editor.focusedPath.isEmpty)
    editor.collapseCompletely(nil)
    try editor.navigate(to: path[3].id)
    var changes: [String?] = []
    editor.onFocusChange = { [weak editor] in changes.append(editor?.focusedWorkspaceRow?.id) }
    for invalid in [other.id, path[3].id, UUID().uuidString] {
        editor.returnToAncestor(invalid)
        precondition(editor.focusedPath == path && changes.isEmpty)
    }

    editor.setMarkedText("새", selectedRange: NSRange(location: 1, length: 0),
                         replacementRange: NSRange(location: NSNotFound, length: 0))
    editor.returnToAncestor(path[1].id)
    precondition(changes == [path[1].id] && editor.focusedPath == Array(path.prefix(2)))
    precondition(editor.string == "결정\n담당자" && editor.workspaceRowID == path[2].id)
    let saved = try editor.workspaceRows()
    precondition(!editor.hasMarkedText() && saved[3].content.first?.text == "새일정")

    editor.returnToAncestor(path[0].id)
    precondition(editor.string == "회의록\n결정" && editor.workspaceRowID == path[1].id)
    editor.goHome(nil)
    precondition(editor.focusedPath.isEmpty && editor.workspaceRowID == path[0].id)
    precondition(changes == [path[1].id, path[0].id, nil])
}

@MainActor
private func checkCenteredRow() throws {
    let frame = NSRect(x: 0, y: 0, width: 720, height: 647)
    let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: frame)
    let scroll = editor.makeScrollView()
    scroll.scrollerStyle = .overlay
    let rows = (0..<128).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의 안건 \($0)")]) }
    try editor.loadWorkspace(rows)
    window.contentView = scroll
    window.makeFirstResponder(editor)
    let local = editor.selectedRange()
    editor.revealPeer(at: 52, offset: 0, center: true)
    precondition(editor.selectedRange() == local)
    let target = editor.lines[52].start
    editor.setSelectedRange(NSRange(location: target, length: 0))
    let width = editor.visibleRect.width
    scroll.scrollerStyle = .legacy
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    precondition(editor.visibleRect.width < width && editor.workspaceRowID == rows[52].id)
    precondition(abs(editor.presenceCaret(at: target)!.midY - editor.visibleRect.midY) <= 1)

    // A user who scrolled away before the scrollbar appeared keeps their viewport.
    scroll.scrollerStyle = .overlay
    editor.scroll(NSPoint(x: 0, y: editor.visibleRect.minY + 100))
    let origin = editor.visibleRect.minY
    scroll.scrollerStyle = .legacy
    precondition(editor.visibleRect.minY == origin)
}
