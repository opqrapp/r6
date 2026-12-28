import AppKit

/// Exercise NSTableView's clickedRow and action. Opening runs on the next main-actor turn.
@MainActor
func clickFindResult(_ list: FindList, row: Int) throws {
    guard let window = list.window, list.items.indices.contains(row) else { throw SyncFailure.invalid }
    window.contentView?.layoutSubtreeIfNeeded()
    list.scrollRowToVisible(row)
    window.displayIfNeeded()
    CATransaction.flush()
    let cell = list.frameOfCell(atColumn: 0, row: row).intersection(list.visibleRect)
    guard !cell.isEmpty else { throw WorkspaceIssue("클릭할 검색 결과가 보이지 않습니다.") }
    let point = list.convert(NSPoint(x: cell.midX, y: cell.midY), to: nil)
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    let down = event(.leftMouseDown)
    window.postEvent(event(.leftMouseUp), atStart: true)
    list.mouseDown(with: down)
}

@MainActor
func checkFindRefocus(_ owner: WorkspaceWindow, query: String, hits: [FindHit], row: Int) {
    let find = owner.panel.find
    let list = find.list
    let input = find.search.input
    let layout = owner.paneLayout
    let scroll = list.visibleRect.origin
    let caret = owner.editor?.selectedRange()
    let selected = hits[row]
    func checkResults() {
        precondition(owner.panel.isSearching && owner.finding.active && owner.finding.tabs == nil)
        precondition(owner.paneLayout == layout && owner.currentID == selected.item.id.documentID)
        precondition(owner.editor?.selectedRange() == caret && owner.editor?.findRanges.isEmpty == true)
        precondition(find.search.stringValue == query && find.recent.first?.query == query)
        precondition(list.items == hits && list.selectedRow == row && list.visibleRect.origin == scroll)
        precondition(find.body.scroll.documentView === list && list.visibleRect.intersects(list.rect(ofRow: row)))
        precondition(find.footer.path.title == selected.item.displayPath)
        precondition(find.footer.count.stringValue == "\(row + 1)/\(hits.count)")
    }
    precondition(owner.window?.firstResponder === owner.editor)
    checkResults()
    for attempt in 0..<2 {
        if attempt == 1 { input.setSelectedRange(NSRange(location: 1, length: 0)) }
        owner.quickMove(nil)
        precondition(owner.window?.firstResponder === input && input.string == query)
        precondition(input.selectedRange() == NSRange(0..<query.utf16.count))
        checkResults()
    }
}
