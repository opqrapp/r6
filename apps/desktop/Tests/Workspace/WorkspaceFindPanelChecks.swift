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
    let message = find.body.message
    let recovery = find.body.recovery
    let count = find.footer.count
    let previous = find.footer.previous
    let next = find.footer.next
    let down = #selector(NSResponder.moveDown(_:))
    let up = #selector(NSResponder.moveUp(_:))
    let enter = #selector(NSResponder.insertNewline(_:))
    func type(_ text: String) {
        input.selectAll(nil)
        input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    func checkIdle() {
        precondition(!owner.finding.active && find.searchTask == nil)
        precondition(list.items.isEmpty && list.selectedRow == -1 && find.body.scroll.documentView === find.body.history)
        precondition(message.isHidden && recovery.isHidden && find.footer.isHidden && !find.header.pin.isEnabled)
    }
    func checkNoMatches(_ action: FindRecovery) async throws {
        try await waitForFind { !owner.finding.isLoading && find.searchTask == nil }
        precondition(list.items.isEmpty && !message.isHidden && !recovery.isHidden)
        precondition(recovery.title == action.rawValue && count.stringValue == "0/0" && !find.footer.isHidden)
    }

    checkIdle()
    type("발표")
    type("  ")
    checkIdle()
    chooseFindItem(find.header.filtersMenu(), "정규식")
    checkIdle()
    type("발표[")
    try await checkNoMatches(.literal)
    precondition(message.stringValue == "정규식을 확인해 주세요" && !find.header.pin.isEnabled)
    recovery.performClick(nil)
    try await checkNoMatches(.clear)
    precondition(input.string == "발표[" && !find.header.options.regex)
    recovery.performClick(nil)
    checkIdle()
    chooseFindItem(find.header.filtersMenu(), "정규식")
    let pattern = "^발표 1$"
    type(pattern)
    try await waitForFind { list.items.count == 1 && !owner.finding.isLoading && find.searchTask == nil }
    find.header.pin.performClick(nil)
    precondition(find.pinIndex == 0)
    type(pattern.decomposedStringWithCanonicalMapping)
    try await checkNoMatches(.unfiltered)
    precondition(find.pinIndex == nil)
    type(pattern)
    try await waitForFind { list.items.count == 1 && find.pinIndex == 0 }
    find.header.pin.performClick(nil)
    chooseFindItem(find.header.scopeMenu(), "현재 문서")
    chooseFindItem(find.header.filtersMenu(), "본문")
    try await waitForFind { list.items.count == 1 && find.searchTask == nil }
    let bar = find.header.searchBar
    let clearButton = find.search.clearButton
    window.contentView?.layoutSubtreeIfNeeded()
    let center = NSPoint(x: clearButton.bounds.midX, y: clearButton.bounds.midY)
    let point = clearButton.convert(center, to: bar.superview)
    precondition(window.firstResponder === input && input.string == pattern && !clearButton.isHidden)
    precondition(bar.hitTest(point) === clearButton)
    clearButton.performClick(nil)
    checkIdle()
    precondition(owner.panel.isSearching && window.firstResponder === input)
    precondition(input.string.isEmpty && find.search.stringValue.isEmpty && clearButton.isHidden)
    precondition(find.header.currentOnly && find.header.targetType == .body && find.header.options.regex)
    type("발표 40")
    try await checkNoMatches(.unfiltered)
    precondition(!clearButton.isHidden)
    recovery.performClick(nil)
    try await checkNoMatches(.everywhere)
    precondition(find.header.currentOnly && input.string == "발표 40")
    recovery.performClick(nil)
    try await waitForFind { list.items.count == 1 && !find.header.currentOnly }
    precondition(list.selected?.item.id.documentID == entries[39].id && owner.currentID == entries[39].id)
    type("문서")
    try await checkNoMatches(.clear)
    type("발표")
    try await waitForFind { list.items.count == 40 }
    try await checkFindHeader(owner)
    precondition(count.stringValue == "1/40" && !previous.isEnabled && next.isEnabled)
    chooseFindItem(find.header.filtersMenu(), "단어 단위 일치")
    try await waitForFind { list.items.count == 40 && find.header.options.wholeWord }
    input.setSelectedRange(NSRange(location: 1, length: 0))
    let initial = owner.currentID
    let layout = owner.paneLayout
    let caret = owner.editor?.selectedRange()
    func checkSelection() {
        precondition(list.items.first?.item.id.documentID == initial && list.selected != nil)
        precondition(owner.currentID == list.selected?.item.id.documentID && owner.finding.opening == nil)
        precondition(owner.panes.contents[initialTab]?.editor.selectedRange() == caret)
        precondition(owner.editor?.findRanges == [NSRange(location: 0, length: 2)])
        precondition(window.firstResponder === input && input.string == "발표")
        precondition(input.selectedRange() == NSRange(location: 1, length: 0))
        precondition(find.footer.path.title == list.selected?.item.displayPath)
        if list.selectedRow == 0 {
            precondition(owner.paneLayout == layout && owner.finding.tabs == nil)
        } else {
            precondition(owner.finding.tabs?.temporary == owner.paneLayout.activeTab?.id)
            precondition(owner.paneLayout.tabs.count == layout.tabs.count + 1)
        }
    }
    input.doCommand(by: up)
    precondition(list.selectedRow == 0)
    checkSelection()
    input.doCommand(by: down)
    precondition(list.selectedRow == 1)
    checkSelection()
    input.doCommand(by: up)
    precondition(list.selectedRow == 0)
    checkSelection()
    next.performClick(nil)
    precondition(count.stringValue == "2/40" && previous.isEnabled)
    checkSelection()
    previous.performClick(nil)
    precondition(list.selectedRow == 0 && !previous.isEnabled)
    checkSelection()
    let last = entries.count - 1
    list.select(last)
    input.doCommand(by: down)
    checkSelection()
    precondition(count.stringValue == "40/40" && !next.isEnabled)
    let selected = list.selected!.id
    let rect = list.rect(ofRow: last)
    precondition(list.visibleRect.intersects(rect))
    window.setContentSize(NSSize(width: 900, height: 450))
    window.contentView?.layoutSubtreeIfNeeded()
    split.setPosition(210, ofDividerAt: 0)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.selectedRow == last && list.visibleRect.intersects(rect))
    find.header.pin.performClick(nil)
    precondition(find.pins.count == 1)
    owner.quickMove(nil)
    precondition(input.selectedRange() == NSRange(location: 0, length: 2))
    type("발표 2")
    type("발표 3")
    try await waitForFind { list.items.first?.item.text == "발표 3" }
    precondition(owner.currentID == entries[2].id && window.firstResponder === input)
    type("")
    checkIdle()
    precondition(owner.currentID == initial && owner.editor?.findRanges.isEmpty == true)
    precondition(find.header.options.wholeWord && find.recent.isEmpty)
    chooseFindItem(find.header.filtersMenu(), "단어 단위 일치")
    input.doCommand(by: down)
    input.doCommand(by: enter)
    try await waitForFind { list.selected?.id == selected }
    precondition(find.header.options.wholeWord && input.string == "발표" && owner.currentID == selected.item.documentID)
    precondition(owner.panel.isSearching && list.visibleRect.intersects(rect))
    find.header.pin.performClick(nil)
    precondition(find.pins.isEmpty)

    // A refresh must preserve the selected match even when earlier results change.
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "발표")])
    let added = try store.create(.document, name: "문서 0", parent: nil, rows: [row])
    try owner.refreshRemote([added.id])
    try await waitForFind { list.items.count == 41 }
    precondition(list.selected?.id == selected && list.items.first?.item.id.documentID == initial)

    // Neither a new occurrence with the same ID nor a removed hit may redirect Return.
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
        precondition(count.stringValue == "–/\(expected)" && find.footer.path.isHidden)
        input.doCommand(by: enter)
        precondition(owner.panel.isSearching && owner.currentID == initial && owner.paneLayout == layout)
        precondition(list.selectedRow == -1 && message.stringValue.contains("다시 선택하세요"))
    }
    input.doCommand(by: down)
    precondition(owner.currentID == initial && list.selected?.item.id.documentID == initial)
    let results = list.items
    find.footer.path.performClick(nil)
    precondition(owner.paneLayout.activeTab?.id == initialTab)
    checkFindRefocus(owner, query: "발표", hits: results, row: 0)

    // Clicking a distant row must retain the original ranking and the scrolled list.
    let clicked = results.lastIndex { $0.item.id.documentID != entries[4].id }!
    try await clickFindResult(owner, row: clicked)
    precondition(list.visibleRect.minY > 0 && owner.paneLayout.previewTabID == nil)
    checkFindRefocus(owner, query: "발표", hits: results, row: clicked)
    precondition(find.header.options.wholeWord && find.recent.first?.options.wholeWord == true)

    // A refresh after ⌘K must not start another preview or rank the committed document first.
    let extra = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "추가 발표")])
    let update = try store.create(.document, name: "갱신", parent: nil, rows: [extra])
    try owner.refreshRemote([update.id])
    try await waitForFind { list.items.count == results.count + 1 && find.searchTask == nil }
    precondition(list.items.first?.item.id.documentID == initial && list.selected == results[clicked])
    precondition(owner.finding.preview == nil && owner.editor?.findRanges.isEmpty == true)
    precondition(window.firstResponder === input && input.selectedRange() == NSRange(0..<2))

    let committed = owner.paneLayout
    let savedEditor = owner.editor!
    let savedSelection = savedEditor.selectedRange()
    type("발표 5")
    try await waitForFind { list.selected?.item.id.documentID == entries[4].id }
    precondition(owner.currentID == entries[4].id && count.stringValue == "1/1")
    precondition(owner.finding.tabs?.temporary != nil && window.firstResponder === input)

    // Closing the panel releases the temporary tab before returning focus to the committed editor.
    owner.rail.search.performClick(nil)
    precondition(!owner.anySidebarVisible && !owner.finding.active && owner.finding.tabs == nil)
    precondition(owner.paneLayout == committed && owner.editor === savedEditor)
    precondition(window.firstResponder === savedEditor && savedEditor.selectedRange() == savedSelection)
    owner.rail.search.performClick(nil)
    precondition(window.firstResponder === input && input.string == "발표 5")
    precondition(input.selectedRange() == NSRange(0..<input.string.utf16.count) && find.header.options.wholeWord)
    try await waitForFind { list.selected?.item.id.documentID == entries[4].id }
    let temporary = owner.paneLayout.activeTab?.id
    precondition(temporary == owner.finding.tabs?.temporary && window.firstResponder === input)
    let matches = list.items
    input.doCommand(by: enter)
    precondition(owner.currentID == entries[4].id && owner.paneLayout.previewTabID == nil)
    precondition(owner.paneLayout.activeTab?.id == temporary)
    checkFindRefocus(owner, query: "발표 5", hits: matches, row: 0)
    try await checkFindDocumentSwitch(owner, from: entries[4].id, to: entries[0].id)
    owner.panel.cancel()
    precondition(!find.header.currentOnly && find.recent.first?.currentOnly == true)
    precondition(owner.currentID == entries[4].id && window.firstResponder === owner.editor)
    checkFindBodyLayout()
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
        let passage = fields[0].attributedStringValue
        let match = (passage.string as NSString).range(of: "예산")
        precondition(match.location != NSNotFound && fields[1].stringValue == hit.item.id.workspaceID)
        precondition(passage.attribute(.backgroundColor, at: match.location, effectiveRange: nil) != nil)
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

    // The close button and an active search icon both hide the whole group.
    rail.search.performClick(nil)
    let headers = owner.panelHost(.search).subviews.compactMap { $0 as? SidebarPanelHeader }
    let header = headers.first { $0.grip.mode == .search }!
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
    precondition(window.firstResponder === owner.editor && !owner.temporarilyRevealed)
    rail.favorites.performClick(nil)
    owner.quickMove(nil)
    check([.favorites, .search])
    escape()
    check([])
    print("찾기 분할 묶음과 단독 전환, ⌘K·Esc 이전 배치 복원, 제목과 상태바에서 묶음 닫기 통과")
}
