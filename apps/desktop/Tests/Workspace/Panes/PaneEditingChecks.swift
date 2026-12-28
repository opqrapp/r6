import AppKit

@MainActor
func checkPaneEditing() throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의")]),
                WorkspaceRow(depth: 1, content: [.init(type: .text, text: "결정")]),
                WorkspaceRow(depth: 0, content: [.init(type: .text, text: "다음")])]
    let doc = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    let session = try DocumentSession(id: doc.id, snapshot: store.load(doc.id), store: store)
    let frame = NSRect(x: 0, y: 0, width: 1_360, height: 540)
    let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var changes = 0
    func attach(_ scroll: NSScrollView, at x: CGFloat) -> OutlineEditor {
        let view = scroll.documentView as! OutlineEditor
        scroll.setFrameOrigin(NSPoint(x: x, y: 0))
        window.contentView!.addSubview(scroll)
        view.allowsMotion = false
        view.onWorkspaceChange = { [weak session, weak view] change in
            guard let view else { return }
            changes += 1
            session?.changed(change, from: view)
        }
        view.onPaneActivate = { [weak session, weak view] in
            if let view { session?.activate(view) }
        }
        return view
    }

    let left = attach(session.scroll, at: 0)
    window.makeFirstResponder(left)
    left.setSelectedRange(NSRange(location: 0, length: 2))
    let rightScroll = try session.duplicateView(from: left).scroll
    let right = attach(rightScroll, at: 680)
    precondition(right.selectedRange() == NSRange(location: 2, length: 0) && left.selectedRange().length == 2)
    precondition(left.textStorage !== right.textStorage && left.string == right.string)
    precondition(left.sharedUndo === right.sharedUndo && !session.undo.canUndo && !session.dirty)
    let here = NSRange(location: NSNotFound, length: 0)
    left.setSelectedRange(NSRange(location: 0, length: 0))
    left.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(left.hasMarkedText() && right.string == "회의\n결정\n다음" && !session.dirty)
    session.activate(right)
    window.makeFirstResponder(right)
    precondition(session.editor === right && left.string == right.string && changes == 1)
    precondition(right.selectedRange().location == 3 && right.string.hasPrefix("값회의"))

    try checkUnchangedSelection(window: window, left: left, right: right)

    right.focus(on: 2)
    right.insertText("후속 ", replacementRange: here)
    precondition(left.string == "값회의\n결정\n후속 다음" && right.string == "후속 다음")
    precondition(left.focusID == nil && right.workspaceRowID == rows[2].id)
    window.makeFirstResponder(left)
    precondition(session.editor === left)
    left.fold(true, at: 0)
    precondition(left.string == "값회의\n후속 다음" && right.visibility.folded.isEmpty)
    left.setSelectedRange(NSRange(location: 1, length: 0))
    left.insertNewline(nil)
    precondition(left.outline === right.outline && left.outline.rows.count == 4 && right.workspaceRowID == rows[2].id)
    right.undo(nil)
    precondition(left.outline.rows.count == 3 && right.string == "후속 다음")
    try session.save(to: store)
    let saved = try store.load(doc.id)
    precondition(saved.rows.map { $0.content.first?.text } == ["값회의", "결정", "후속 다음"])

    // Even a retained NSView is no longer a valid undo target after removal.
    session.releaseView(right)
    rightScroll.removeFromSuperview()
    left.undo(nil)
    precondition(session.editors.count == 1 && left.outline.rows[2].text == "다음")
    left.redo(nil)
    precondition(left.outline.rows[2].text == "후속 다음")
    try session.save(to: store)

    left.setSelectedRange(NSRange(location: 0, length: 0))
    left.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    let next = attach(try session.duplicateView(from: left).scroll, at: 680)
    precondition(!left.hasMarkedText() && next.string == left.string && next.string.hasPrefix("한값회의"))
    precondition(next.visibility.folded == left.visibility.folded)
    precondition(next.lines.count == left.lines.count && next.string == left.string)
    left.fold(false, at: 0)
    left.setSelectedRange(NSRange(location: left.lines[1].start, length: 0))
    left.insertText("추가", replacementRange: here)
    precondition(!next.string.contains("결정") && next.outline.rows[1].text == "추가결정")
    next.fold(false, at: 0)
    precondition(next.string == left.string)
    next.fold(true, at: 0)
    precondition(left.string.contains("추가결정") && !next.string.contains("결정"))
    try checkPaneCheckbox(window: window, session: session, left: left, right: next)
    try session.save(to: store)
    try checkPaneRemote(session, store: store)
    print("패널별 위치와 접기, 한글 조합 확정, 문서별 저장·실행 취소와 원격 변경 반영 통과")
}

@MainActor
private func checkUnchangedSelection(window: NSWindow, left: OutlineEditor, right: OutlineEditor) throws {
    window.makeFirstResponder(left)
    let selected = NSRange(location: 0, length: "값회의\n결정".utf16.count)
    left.setSelectedRange(selected)
    window.makeFirstResponder(right)
    right.setSelectedRange(NSRange(location: right.string.utf16.count, length: 0))
    right.insertNewline(nil)
    precondition(left.string == "값회의\n결정\n다음\n")
    guard left.selectedRange() == selected else {
        throw WorkspaceIssue("다른 패널 마지막 행 줄바꿈 후 첫 두 행 선택 기대 \(selected), 실제 \(left.selectedRange())")
    }
    right.undo(nil)
    precondition(left.string == "값회의\n결정\n다음" && left.selectedRange() == selected)

    right.setSelectedRange(NSRange(location: 0, length: 0))
    right.insertNewline(nil)
    precondition(left.string == "\n값회의\n결정\n다음")
    precondition(left.selectedRange() == NSRange(location: 1, length: selected.length))
    right.undo(nil)
    precondition(left.selectedRange() == selected)

    right.setSelectedRange(NSRange(location: "값회의".utf16.count, length: 0))
    right.insertNewline(nil)
    precondition(left.string == "값회의\n\n결정\n다음" && left.selectedRange().length == 0)
    right.undo(nil)

    let parts = [0, 2].map { NSValue(range: NSRange(location: $0, length: 1)) }
    left.setSelectedRanges(parts, affinity: .downstream, stillSelecting: false)
    let removed = [1, 2].map { NSValue(range: NSRange(location: right.lines[$0].start, length: 1)) }
    right.setSelectedRanges(removed, affinity: .downstream, stillSelecting: false)
    right.deleteBackward(nil)
    precondition(left.string == "값회의\n정\n음" && left.selectedRanges == parts)
    right.undo(nil)
    precondition(left.string == "값회의\n결정\n다음" && left.selectedRanges == parts)

    // A newline between disjoint selections moves only the later range.
    let separated = [0, left.lines[2].start].map { NSValue(range: NSRange(location: $0, length: 1)) }
    left.setSelectedRanges(separated, affinity: .downstream, stillSelecting: false)
    right.setSelectedRange(NSRange(location: "값회의\n결".utf16.count, length: 0))
    right.insertNewline(nil)
    precondition(left.string == "값회의\n결\n정\n다음")
    let shifted = [0, left.lines[3].start].map { NSValue(range: NSRange(location: $0, length: 1)) }
    guard left.selectedRanges == shifted else {
        throw WorkspaceIssue("다른 패널에서 두 선택 사이를 줄바꿈한 뒤 기대 \(shifted), 실제 \(left.selectedRanges)")
    }
    right.undo(nil)
    precondition(left.string == "값회의\n결정\n다음" && left.selectedRanges == separated)
}

@MainActor
private func checkPaneCheckbox(window: NSWindow, session: DocumentSession,
                               left: OutlineEditor, right: OutlineEditor) throws {
    left.changeStyle(.unchecked, at: 0)
    precondition(right.outline.rows[0].style == .unchecked)
    right.textLayoutManager?.textViewportLayoutController.layoutViewport()
    guard let button = right.visibleRows().first?.taskButton else { throw SyncFailure.invalid }
    let point = right.convert(NSPoint(x: button.midX, y: button.midY), to: nil)
    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 1, clickCount: 1, pressure: 1)!
    precondition(window.firstResponder === left)
    right.mouseDown(with: event)
    precondition(session.editor === right && window.firstResponder === right && left.outline.rows[0].style == .checked)
    left.undo(nil)
    precondition(left.outline.rows[0].style == .unchecked && left.outline === right.outline)
    window.makeFirstResponder(left)
}

@MainActor
private func checkPaneRemote(_ session: DocumentSession, store: WorkspaceStore) throws {
    let id = session.id
    let views = session.editors
    precondition(views.count == 2)
    let first = views[0], second = views[1]
    second.focus(on: 2)
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    for view in views { view.trackSharedEdits = true }
    session.undo.removeAllActions()
    var rows = try store.load(id).rows
    let rowID = rows[2].id
    let previous = try store.syncTextPositions(in: id, row: rowID)!
    let content = first.workspace
    let edit = RemoteEdit(document: id, before: [rowID: previous], single: rowID, boundary: nil)
    rows[2].content = [.init(type: .text, text: "공유한 글")]
    let revision = try store.save(id, revision: session.revision, rows: rows)
    try session.receive(edit, from: store, revision: revision)
    precondition(first.workspace === content && first.string.hasSuffix("공유한 글") && second.string == "공유한 글")
    precondition(!session.dirty && first.outline === second.outline && !session.undo.canUndo)
    let added = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞에 삽입")])
    let next = try store.save(id, revision: revision, rows: [added] + rows)
    try session.receive(RemoteEdit(document: id, before: [:], boundary: nil), from: store, revision: next)
    precondition(first.string.hasPrefix("앞에 삽입\n") && second.workspaceRowID == rowID && second.string == "공유한 글")
    precondition(first.workspace === second.workspace && first.outline === second.outline)
    precondition(!session.dirty && session.revision == next)

    // Undo an edit from a different pane after the surrounding tree acquired new local IDs.
    first.setSelectedRange(NSRange(location: 0, length: 0))
    first.insertText("내 글 ", replacementRange: NSRange(location: NSNotFound, length: 0))
    try session.save(to: store)
    let snapshot = try store.load(id)
    let external = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "다른 사람")])
    let final = try store.save(id, revision: snapshot.revision, rows: [external] + snapshot.rows)
    try session.receive(RemoteEdit(document: id, before: [:], boundary: nil), from: store, revision: final)
    second.undo(nil)
    precondition(first.string.hasPrefix("다른 사람\n앞에 삽입\n"))
    precondition(second.string == "공유한 글" && second.workspaceRowID == rowID)
    second.redo(nil)
    precondition(first.string.hasPrefix("다른 사람\n내 글 앞에 삽입\n"))
    precondition(first.outline === second.outline && second.workspaceRowID == rowID)
    try session.save(to: store)
    let stored = try store.load(id)
    precondition(stored.rows == [external] + snapshot.rows)
}
