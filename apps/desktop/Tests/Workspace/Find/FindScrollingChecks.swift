import AppKit

@MainActor
func checkFindScrolling(in fixture: SyncServerFixture) async throws {
    let store = try fixture.store("찾기 스크롤")
    defer { clearNavigationHistory(store) }
    let needle = "목표점"
    func row(_ text: String) -> WorkspaceRow {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    }
    func document(_ name: String, last: String) throws -> WorkspaceEntry {
        let rows = (0..<360).map { index in
            let wrapped = index > 24 && index.isMultiple(of: 3)
            return row("기록 \(index) " + (wrapped ? String(repeating: "일정 검토 ", count: 20) : ""))
        }
        return try store.create(.document, name: name, parent: nil, rows: rows + [row(last)])
    }

    let existing = try document("열린 탭", last: needle + " 확인")
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    try owner.start()
    let other = owner.editor!
    other.allowsMotion = false
    other.enclosingScrollView?.scrollerStyle = .legacy
    let long = String(repeating: "한 행 안에서 여러 번 줄바꿈 ", count: 90)
    let home = try document("시작", last: needle + " " + long + "📚 " + needle)
    let unopened = try document("새 탭", last: "문서 끝 " + needle)
    try owner.openDocument(home.id)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.enclosingScrollView?.scrollerStyle = .overlay
    // A narrow editor wraps the occurrences in one row several screens apart.
    window.setContentSize(NSSize(width: 780, height: 440))
    owner.quickMove(nil)
    let layout = owner.paneLayout
    let selection = NSRange(location: editor.lines[8].start, length: 2)
    editor.setSelectedRange(selection)
    editor.scroll(NSPoint(x: 0, y: 80))
    let top = editor.visibleRect.minY
    precondition(top > 0)
    let input = owner.panel.search.input
    let list = owner.panel.find.list
    input.insertText(needle, replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { list.items.count == 4 && list.selectedRow == 0 }
    try await checkCenteredMatch(editor, needle, label: "시작 문서 먼 행")
    let firstTop = editor.visibleRect.minY
    let returnPoint = owner.finding.preview
    let down = #selector(NSResponder.moveDown(_:))
    input.doCommand(by: down)
    try await checkCenteredMatch(editor, needle, last: true, label: "같은 행 마지막 줄")
    precondition(returnPoint != nil && owner.finding.preview === returnPoint)
    precondition(editor.visibleRect.minY > firstTop + editor.visibleRect.height)
    precondition(editor.selectedRange() == selection && window.firstResponder === input)

    var remaining = Set([existing.id, unopened.id])
    for _ in 0..<2 {
        input.doCommand(by: down)
        guard let hit = list.selected, remaining.remove(hit.item.id.documentID) != nil else {
            throw WorkspaceIssue("열린 탭과 아직 열지 않은 문서를 차례로 선택하지 못했습니다.")
        }
        guard let opened = owner.editor, owner.currentID == hit.item.id.documentID, opened !== editor else {
            throw WorkspaceIssue("방향키로 선택한 결과의 문서가 자동으로 열리지 않았습니다.")
        }
        precondition((opened === other) == (owner.currentID == existing.id))
        precondition(window.firstResponder === input && owner.panel.isSearching)
        precondition(editor.findRanges.isEmpty && editor.findMatches == nil && editor.selectedRange() == selection)
        precondition(opened.findMatches?.ranges[360]?.count == 1 && opened.findMatches?.positions[hit.id] != nil)
        try await checkCenteredMatch(opened, needle, label: hit.item.displayPath)
    }

    // A deferred correction for the last arrow must not scroll the restored editor after Escape.
    let up = #selector(NSResponder.moveUp(_:))
    input.doCommand(by: up)
    input.doCommand(by: up)
    precondition(owner.editor === editor && list.selectedRow == 1 && window.firstResponder === input)
    precondition(editor.findMatches?.ranges[360]?.count == 2 && other.findMatches == nil)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await Task.yield()
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(owner.paneLayout == layout && owner.editor === editor && window.firstResponder === editor)
    precondition(editor.findRanges.isEmpty && editor.findMatches == nil && editor.selectedRange() == selection)
    precondition(abs(editor.visibleRect.minY - top) <= 1, "검색 취소 후 화면 위치가 바뀌었습니다.")
    // The very first match must open immediately even if it belongs to a different document.
    owner.quickMove(nil)
    input.insertText("문서 끝", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { list.items.count == 1 && list.selectedRow == 0 && owner.currentID == unopened.id }
    precondition(window.firstResponder === input && owner.panel.isSearching)
    try await checkCenteredMatch(owner.editor!, "문서 끝", label: "첫 결과가 다른 문서에 있는 경우")
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(owner.paneLayout == layout && owner.editor === editor && editor.selectedRange() == selection)
    try await checkVisibleFindMatches(in: owner)
    try await checkFoldedFindMatches(in: owner)
    print("찾기 스크롤, 첫 결과·다른 문서·접힌 가지 자동 열기와 취소·확정 통과")
}

@MainActor
private func checkVisibleFindMatches(in owner: WorkspaceWindow) async throws {
    let needle = "예산"
    let rows = (1...12).map { index in
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(needle) \(index)")])
    }
    let document = try owner.store.create(.document, name: "모두 보이는 결과", parent: nil, rows: rows)
    try owner.openDocument(document.id)
    let editor = owner.editor!
    editor.allowsMotion = false
    let step = ceil(editor.paragraphFonts.bodyRowHeight)
    owner.window?.setContentSize(NSSize(width: 780, height: CGFloat(rows.count) * step + 130))
    owner.quickMove(nil)
    let input = owner.panel.search.input
    let list = owner.panel.find.list
    input.insertText(needle, replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { list.items.count == rows.count && list.selectedRow == 0 }
    list.select(9)
    let down = #selector(NSResponder.moveDown(_:))
    let up = #selector(NSResponder.moveUp(_:))

    // The extra space below the last line permits scrolling even when every result fits.
    for top in [0, step] {
        editor.scroll(NSPoint(x: 0, y: top))
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        let visible = editor.visibleRect
        let adjacent = editor.visibleRows().filter { (9...10).contains($0.index) }
        precondition(abs(visible.minY - top) <= 1 && adjacent.count == 2)
        precondition(adjacent.allSatisfy { $0.first.minY >= visible.minY && $0.last.maxY <= visible.maxY })
        for (command, index) in [(down, 10), (up, 9), (down, 10), (up, 9)] {
            input.doCommand(by: command)
            await Task.yield()
            owner.window?.contentView?.layoutSubtreeIfNeeded()
            let expected = NSRange(location: editor.lines[index].start, length: needle.utf16.count)
            precondition(list.selectedRow == index && editor.findRanges == [expected])
            precondition(owner.window?.firstResponder === input)
            precondition(editor.visibleRect.origin == visible.origin, "이미 보이는 검색 결과로 이동할 때 화면이 움직였습니다.")
        }
    }
    let results = list.items
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.panel.isSearching && owner.window?.firstResponder === editor)
    precondition(editor.selectedRange() == NSRange(location: editor.lines[9].start, length: 0))
    checkFindRefocus(owner, query: needle, hits: results, row: 9)
    owner.panel.cancel()
}

@MainActor
private func checkFoldedFindMatches(in owner: WorkspaceWindow) async throws {
    let needle = "검색"
    let rows = [(0, "맥"), (1, "검색 범위 정하기"), (0, "웹"), (1, "검색 전과 검색 후"),
                (0, "다음 회의"), (1, "사용성 조사 일정 확정")].map { depth, text in
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }
    let document = try owner.store.create(.document, name: "회의록", parent: nil, rows: rows)
    try owner.openDocument(document.id)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.fold(true, at: 2)
    editor.fold(true, at: 0)
    let mac = editor.outline.rows[0].id
    let web = editor.outline.rows[2].id
    let original = editor.visibility.folded
    let selection = NSRange(location: editor.lines.last!.start, length: "사용성 조사".utf16.count)
    editor.setSelectedRange(selection)
    let input = owner.panel.search.input
    let list = owner.panel.find.list
    let down = #selector(NSResponder.moveDown(_:))
    let up = #selector(NSResponder.moveUp(_:))

    for commit in [false, true] {
        owner.quickMove(nil)
        input.insertText(needle, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForFind { list.items.count == 3 && list.selectedRow == 0 }
        let automatic = list.selected!
        let first = NSRange(location: editor.lines[1].start, length: needle.utf16.count)
        precondition(editor.visibility.folded == [web] && editor.findRanges == [first])
        owner.invalidateFindPreview()
        owner.refreshFindPreview(automatic)
        precondition(editor.findMatches?.folded[mac] == 1 && editor.findMatches?.folded[web] == 2)
        precondition(editor.findMatches?.ranges[3]?.count == 2 && editor.findRanges == [first])
        precondition(editor.visibility.folded == [web] && editor.selection().first == editor.outline.rows[5].id)
        input.doCommand(by: down)
        precondition(editor.visibility.folded == [mac] && editor.selection().first == editor.outline.rows[5].id)
        input.doCommand(by: up)
        precondition(editor.visibility.folded == [web] && editor.findRanges.count == 1)
        input.doCommand(by: down)
        input.doCommand(by: down)
        precondition(editor.visibility.folded == [mac] && list.selectedRow == 2)
        owner.invalidateFindPreview()
        owner.refreshFindPreview(automatic)
        precondition(editor.visibility.folded == original && editor.findRanges.isEmpty)
        owner.refreshFindPreview(list.selected!)
        precondition(editor.visibility.folded == [mac] && editor.selectedRange().length == selection.length)
        let position = (editor.string as NSString).range(of: needle, options: .backwards)
        precondition(editor.findRanges == [position] && owner.window?.firstResponder === input)
        if commit {
            input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            precondition(editor.visibility.folded == [mac])
            precondition(editor.selectedRange() == NSRange(location: position.location, length: 0))
        } else {
            input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            precondition(editor.visibility.folded == original && editor.selectedRange() == selection)
        }
        precondition(owner.panel.isSearching == commit && owner.window?.firstResponder === editor)
        if commit { precondition(list.selectedRow == 2 && list.items.count == 3) }
        precondition(editor.findMatches == nil && editor.findRanges.isEmpty)
    }
}

@MainActor
private func checkCenteredMatch(_ editor: OutlineEditor, _ needle: String, last: Bool = false,
                                label: String) async throws {
    // Only measure after the jump. Looking up offscreen fragments beforehand primes TextKit.
    await Task.yield()
    editor.window?.contentView?.layoutSubtreeIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    editor.window?.displayIfNeeded()
    let expected = (editor.string as NSString).range(of: needle, options: last ? .backwards : [])
    guard expected.location != NSNotFound, editor.findRanges == [expected],
          let manager = editor.textLayoutManager,
          let start = manager.location(manager.documentRange.location, offsetBy: expected.location),
          manager.textViewportLayoutController.viewportRange?.contains(start) == true,
          let end = manager.location(start, offsetBy: expected.length),
          let range = NSTextRange(location: start, end: end) else {
        throw WorkspaceIssue("\(label)에서 일치 위치가 화면에 없습니다.")
    }
    var first: NSRect?
    manager.enumerateTextSegments(in: range, type: .selection, options: .rangeNotRequired) { _, rect, _, _ in
        first = rect.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
        return false
    }
    let visible = editor.visibleRect
    guard let first, visible.contains(NSPoint(x: first.midX, y: first.midY)),
          abs(first.midY - visible.midY) <= 2 else {
        throw WorkspaceIssue("\(label)에서 강조가 중앙을 벗어났습니다. 화면 \(visible), 강조 \(String(describing: first))")
    }
    let position = editor.characterIndexForInsertion(at: NSPoint(x: first.midX, y: first.midY))
    guard NSLocationInRange(position, expected) else {
        throw WorkspaceIssue("\(label)에서 강조 가운데가 실제 일치 텍스트와 어긋났습니다.")
    }
}
