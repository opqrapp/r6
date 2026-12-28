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
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    SidebarLayoutModel().save()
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
    try owner.openDocument(entries[0].id, preview: true)
    let initialTab = owner.paneLayout.activeTab!.id
    owner.keepTab(initialTab)
    window.setContentSize(NSSize(width: 900, height: 600))
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    split.setPosition(250, ofDividerAt: 0)
    owner.quickMove(nil)
    let find = owner.panel.find
    let input = find.search.input
    let list = find.list
    let message = find.subviews.compactMap { $0 as? NSTextField }.first!
    let actions = find.header.sidebarActions
    let count = actions[0] as! NSTextField
    let previous = actions[1] as! NSButton
    let next = actions[2] as! NSButton
    precondition(find.search.frame.minY < SidebarColumn.headerHeight)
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
    let pattern = "^발표 1$"
    type(pattern)
    try await waitForFind { list.items.count == 1 && !owner.finding.isLoading && find.searchTask == nil }
    find.header.pin.performClick(nil)
    precondition(find.pinIndex == 0)
    type(pattern.decomposedStringWithCanonicalMapping)
    try await checkNoMatches()
    precondition(find.pinIndex == nil)
    type(pattern)
    try await waitForFind { list.items.count == 1 && find.pinIndex == 0 }
    find.header.pin.performClick(nil)
    type("")
    checkIdle()
    find.header.regex.performClick(nil)
    type("문서")
    try await checkNoMatches()
    type("발표")
    try await waitForFind { list.items.count == 30 }
    let header = count.superview as! SidebarPanelHeader
    precondition(header.superview === owner.panelHost(.search))
    let originalSize = header.frame.size
    header.setFrameSize(NSSize(width: SidebarColumn.minimumWidth, height: SidebarColumn.headerHeight))
    header.layoutSubtreeIfNeeded()
    precondition(actions.allSatisfy { $0.superview === header && header.bounds.contains($0.frame) })
    precondition(header.grip.frame.maxX <= count.frame.minX && count.frame.maxX <= previous.frame.minX)
    precondition(previous.frame.maxX <= next.frame.minX)
    header.setFrameSize(originalSize)
    header.layoutSubtreeIfNeeded()
    precondition(count.stringValue == "1/30+" && !previous.isEnabled && next.isEnabled)
    precondition(!find.header.saved.isEnabled && find.header.pin.isEnabled)
    find.header.wholeWord.performClick(nil)
    try await waitForFind { list.items.count == 30 && find.header.options.wholeWord }
    input.setSelectedRange(NSRange(location: 1, length: 0))
    let initial = owner.currentID
    func checkSelection() {
        precondition(list.items.first?.item.id.documentID == initial)
        precondition(owner.currentID == list.selected?.item.id.documentID)
        precondition(owner.paneLayout.tabIDs.contains(initialTab) && owner.paneLayout.tabs.count <= 2)
        if owner.currentID == initial {
            precondition(owner.paneLayout.activeTab?.id == initialTab)
        } else {
            precondition(owner.paneLayout.previewTabID == owner.paneLayout.activeTab?.id)
        }
        precondition(window.firstResponder === input && input.string == "발표")
        precondition(input.selectedRange() == NSRange(location: 1, length: 0))
        precondition(owner.editor?.findRanges == [NSRange(location: 0, length: 2)])
    }
    checkSelection()
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(list.selectedRow == 1)
    checkSelection()
    input.doCommand(by: #selector(NSResponder.moveUp(_:)))
    precondition(list.selectedRow == 0)
    checkSelection()
    next.performClick(nil)
    precondition(count.stringValue == "2/30+" && previous.isEnabled)
    checkSelection()
    previous.performClick(nil)
    precondition(list.selectedRow == 0 && !previous.isEnabled)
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
    precondition(list.selectedRow == -1 && owner.currentID == initial)
    precondition(count.stringValue == "1건" && next.isEnabled && !previous.isEnabled)
    precondition(owner.editor?.findRanges.isEmpty == true)
    precondition(window.firstResponder === input && input.selectedRange() == NSRange(location: 4, length: 0))
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(list.selectedRow == 0 && owner.currentID == entries[4].id)
    precondition(owner.editor?.findRanges == [NSRange(location: 0, length: 4)])
    precondition(window.firstResponder === input && input.selectedRange() == NSRange(location: 4, length: 0))
    type("발표 2")
    type("발표 3")
    try await waitForFind { list.items.first?.item.text == "발표 3" }
    precondition(owner.currentID == initial && window.firstResponder === input)
    type("")
    checkIdle()
    precondition(owner.currentID == initial && owner.editor?.findRanges.isEmpty == true)
    type("새 검색")
    try await checkNoMatches()
    precondition(find.pinIndex == nil && owner.currentID == initial)
    find.header.wholeWord.performClick(nil)
    precondition(!find.header.options.wholeWord)
    find.restorePin(at: 0)
    // Restoring a pin commits its saved result without changing the search's starting document.
    let restoredDocument = selected.item.documentID
    try await waitForFind { list.selected?.id == selected && owner.currentID == restoredDocument }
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
    precondition(list.selected?.id == selected && list.items.first?.item.id.documentID == initial)

    // Neither a new occurrence with the same ID nor a removed hit may redirect Return.
    owner.quickMove(nil)
    let removed = entries[1].id
    for (text, expected) in [("발표 발표", 42), ("기록", 40)] {
        list.select(list.items.firstIndex { $0.item.id.documentID == removed }!)
        precondition(owner.currentID == removed)
        let document = try store.load(removed)
        var rows = document.rows
        rows[0].content = [.init(type: .text, text: text)]
        _ = try store.save(removed, revision: document.revision, rows: rows)
        try owner.refreshRemote([removed])
        try await waitForFind { list.items.count == expected && list.selectedRow == -1 }
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        precondition(owner.panel.isSearching && owner.currentID == restoredDocument)
        precondition(list.selectedRow == -1 && !message.isHidden)
    }
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(owner.currentID == initial && list.selected?.item.id.documentID == initial)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.panel.isSearching && owner.paneLayout.activeTab?.id == initialTab)
    owner.panel.cancel()
    precondition(owner.currentID == initial)

    owner.quickMove(nil)
    type("발표 5")
    try await waitForFind { list.items.first?.item.id.documentID == entries[4].id }
    precondition(list.selected == nil && owner.currentID == initial)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.currentID == entries[4].id && owner.paneLayout.previewTabID == nil)
    owner.panel.cancel()
    precondition(owner.currentID == entries[4].id && window.firstResponder === owner.editor)
    checkSingleLineFindResults()
    checkGroupedFindPanel(owner)
}

@MainActor
private func checkSingleLineFindResults() {
    let list = FindList()
    let hits = ["개인", "팀"].map { space in
        let id = FindItem.ID(workspaceID: space, documentID: "문서", target: .row(id: "행", offset: 0))
        let text = "매우 긴 앞 문맥과 👩‍💻 예산\n확정"
        let item = FindItem(id: id, path: "\(space) › 자료 › 회의록", text: text)
        return FindHit(item: item, occurrence: 0, ranges: [(text as NSString).range(of: "예산")])
    }
    list.show(hits, keeping: nil)
    for (i, hit) in hits.enumerated() {
        let cell = list.tableView(list, viewFor: list.tableColumns[0], row: i)!
        cell.setFrameSize(NSSize(width: SidebarColumn.minimumWidth - 20, height: list.rowHeight))
        cell.layoutSubtreeIfNeeded()
        let fields = cell.subviews.compactMap { $0 as? NSTextField }.sorted { $0.frame.minX < $1.frame.minX }
        precondition(fields.count == 2 && fields.allSatisfy { $0.maximumNumberOfLines == 1 })
        precondition(fields[0].frame.maxX < fields[1].frame.minX && fields[0].frame.intersects(cell.bounds))
        precondition(fields[0].stringValue == "예산↵확정" && fields[1].stringValue == hit.item.path)
        precondition(fields[0].attributedStringValue.attribute(.backgroundColor, at: 0, effectiveRange: nil) != nil)
        precondition(cell.toolTip?.contains(hit.item.path) == true)
    }
}

@MainActor
private func checkGroupedFindPanel(_ owner: WorkspaceWindow) {
    let window = owner.window!
    let rail = owner.rail
    let input = owner.panel.search.input
    window.setContentSize(NSSize(width: 1100, height: 750))
    window.contentView?.layoutSubtreeIfNeeded()
    owner.movePanel(.settings, to: .full(.left))

    func check(_ modes: [SidebarMode], line: UInt = #line) {
        precondition(owner.sidebarModes(.left) == [.settings], "왼쪽 패널 변경 \(line)")
        precondition(owner.sidebarModes(.right) == modes, "오른쪽 패널 불일치 \(line)")
        for button in rail.right.buttons {
            precondition(button.state == (modes.contains(button.mode) ? .on : .off), "아이콘 불일치 \(line)")
        }
    }
    func escape() {
        precondition(window.firstResponder === input)
        input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        precondition(window.firstResponder === owner.editor && !owner.temporarilyRevealed)
    }

    // A deliberate split has no temporary search to return from.
    rail.favorites.performClick(nil)
    check([.favorites])
    owner.movePanel(.search, to: .split(.favorites, above: false))
    check([.favorites, .search])
    owner.quickMove(nil)
    escape()
    check([])

    rail.explorer.performClick(nil)
    check([.pins])
    owner.quickMove(nil)
    owner.quickMove(nil)
    check([.favorites, .search])
    escape()
    check([.pins])

    owner.movePanel(.comments, to: .split(.pins, above: false))
    check([.pins, .comments])
    rail.search.performClick(nil)
    check([.favorites, .search])
    escape()
    check([.pins, .comments])

    // The close button and either highlighted icon hide the group, unlike Escape.
    rail.search.performClick(nil)
    let header = owner.panel.find.header.sidebarActions[0].superview as! SidebarPanelHeader
    let label = "즐겨찾기 · 찾기 함께 닫기"
    guard let close = header.subviews.compactMap({ $0 as? PaneButton }).first(where: { $0.toolTip == label }),
          close.accessibilityLabel() == label else {
        preconditionFailure("찾기 닫기 버튼이 함께 닫히는 패널을 안내하지 않습니다.")
    }
    close.performClick(nil)
    check([])
    owner.quickMove(nil)
    precondition(owner.temporarilyRevealed)
    escape()
    check([])
    rail.search.performClick(nil)
    check([.favorites, .search])
    rail.favorites.performClick(nil)
    check([])
    precondition(window.firstResponder === owner.editor)
    rail.favorites.performClick(nil)
    check([.favorites, .search])
    rail.search.performClick(nil)
    check([])
    print("찾기 분할 묶음과 단독 전환, ⌘K·Esc 이전 배치 복원, 제목과 상태바에서 묶음 닫기 통과")
}
