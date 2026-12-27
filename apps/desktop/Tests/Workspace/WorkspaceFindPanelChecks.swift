import AppKit

@MainActor
func waitForFind(line: UInt = #line, _ condition: () -> Bool) async throws {
    for _ in 0..<300 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw WorkspaceIssue("찾기 패널이 갱신되지 않았습니다. 검사 위치 \(line)")
}

@MainActor
func checkFindPanel(_ directory: URL) async throws {
    let store = try WorkspaceStore(url: directory.appending(component: "검색.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let entries = try (1...40).map { index in
        let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "발표 \(index)")])
        return try store.create(.document, name: "문서 \(index)", parent: nil, rows: [row])
    }
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    split.setPosition(250, ofDividerAt: 0)
    owner.quickMove(nil)
    let find = owner.panel.find
    let input = find.search.input
    let list = find.list
    let message = find.subviews.compactMap { $0 as? NSTextField }.first!
    let count = find.header.subviews.compactMap { $0 as? NSTextField }.first {
        !$0.isEditable && $0.stringValue != "찾기"
    }!
    func type(_ text: String) {
        input.selectAll(nil)
        input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    func checkIdle() {
        precondition(!owner.finding.active && find.searchTask == nil)
        precondition(list.items.isEmpty && list.selectedRow == -1)
        precondition(message.isHidden && count.isHidden && !find.header.pin.isEnabled)
    }
    func checkNoMatches() async throws {
        try await waitForFind { !owner.finding.isLoading && find.searchTask == nil }
        precondition(list.items.isEmpty && !message.isHidden && message.stringValue == "검색 결과가 없습니다.")
        precondition(!count.isHidden && count.stringValue == "0/0")
    }

    checkIdle()
    type("발표")
    type("  ")
    checkIdle()
    find.header.regex.performClick(nil)
    checkIdle()
    find.header.regex.performClick(nil)
    type("문서")
    try await checkNoMatches()
    type("발표")
    try await waitForFind { list.items.count == 30 }
    precondition(!find.header.saved.isEnabled && find.header.pin.isEnabled)
    find.header.wholeWord.performClick(nil)
    try await waitForFind { list.items.count == 30 && find.header.options.wholeWord }
    input.setSelectedRange(NSRange(location: 1, length: 0))
    func checkSelection() {
        precondition(owner.currentID == list.selected?.item.id.documentID)
        precondition(window.firstResponder === input && input.string == "발표")
        precondition(input.selectedRange() == NSRange(location: 1, length: 0))
        precondition(owner.editor?.findRanges == [NSRange(location: 0, length: 2)])
    }
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(list.selectedRow == 1)
    checkSelection()
    input.doCommand(by: #selector(NSResponder.moveUp(_:)))
    precondition(list.selectedRow == 0)
    checkSelection()
    list.select(29)
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    try await waitForFind { list.items.count == 40 && list.selectedRow == 30 }
    checkSelection()
    let last = entries.count - 1
    list.select(last)
    let selected = list.selected!.id
    let rect = list.rect(ofRow: last)
    precondition(list.visibleRect.intersects(rect))
    window.setContentSize(NSSize(width: 900, height: 450))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.visibleRect.intersects(rect))
    split.setPosition(210, ofDividerAt: 0)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.selectedRow == last)
    find.header.pin.performClick(nil)
    precondition(find.pins.count == 1 && find.header.saved.isEnabled)
    owner.quickMove(nil)
    precondition(input.selectedRange() == NSRange(location: 0, length: 2))
    type("발표 5")
    try await waitForFind { list.items.first?.item.text == "발표 5" }
    precondition(list.selectedRow == 0 && owner.currentID == entries[4].id)
    precondition(owner.editor?.findRanges == [NSRange(location: 0, length: 4)])
    precondition(window.firstResponder === input && input.selectedRange() == NSRange(location: 4, length: 0))
    type("발표 2")
    type("발표 3")
    try await waitForFind { list.items.first?.item.text == "발표 3" }
    precondition(owner.currentID == entries[2].id && window.firstResponder === input)
    type("")
    checkIdle()
    precondition(owner.currentID == entries[2].id && owner.editor?.findRanges.isEmpty == true)
    type("새 검색")
    try await checkNoMatches()
    precondition(find.pinIndex == nil && owner.currentID == entries[2].id)
    find.header.wholeWord.performClick(nil)
    precondition(!find.header.options.wholeWord)
    find.restorePin(at: 0)
    try await waitForFind { list.selected?.id == selected && owner.currentID == selected.item.documentID }
    precondition(find.header.options.wholeWord && find.search.stringValue == "발표")
    precondition(owner.panel.isSearching && list.visibleRect.intersects(rect))
    find.header.pin.performClick(nil)
    precondition(find.pins.isEmpty)
    list.scrollRowToVisible(0)
    window.setContentSize(NSSize(width: 900, height: 340))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.visibleRect.intersects(list.rect(ofRow: 0)) && !list.visibleRect.intersects(rect))
    // A refresh must preserve the selected match even when earlier results change.
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "발표")])
    let added = try store.create(.document, name: "문서 0", parent: nil, rows: [row])
    try owner.refreshRemote([added.id])
    try await waitForFind { list.items.count == 41 }
    precondition(list.selected?.id == selected)

    // Losing the selected result during sync must not redirect Return to a different document.
    owner.quickMove(nil)
    let removed = entries[1].id
    list.select(list.items.firstIndex { $0.item.id.documentID == removed }!)
    precondition(owner.currentID == removed)
    let document = try store.load(removed)
    var rows = document.rows
    rows[0].content = [.init(type: .text, text: "기록")]
    _ = try store.save(removed, revision: document.revision, rows: rows)
    try owner.refreshRemote([removed])
    try await waitForFind { list.items.count == 40 && list.selectedRow == -1 }
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.panel.isSearching && owner.currentID == removed)
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(owner.currentID == added.id)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    try await waitForFind { owner.currentID == added.id }
    precondition(owner.panel.isSearching)
    owner.panel.cancel()
}
