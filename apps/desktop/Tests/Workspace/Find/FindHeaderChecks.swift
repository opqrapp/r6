import AppKit

@MainActor
func chooseFindItem(_ menu: NSMenu, _ name: String) {
    let index = menu.indexOfItem(withTitle: name)
    precondition(index >= 0 && menu.items[index].isEnabled, name)
    menu.performActionForItem(at: index)
}

@MainActor
func checkFindHeader(_ owner: WorkspaceWindow) async throws {
    let find = owner.panel.find
    let header = find.header
    let input = find.search.input
    let list = find.list
    let home = owner.currentID
    let caret = NSRange(location: 1, length: 0)
    let targets = ["모든 유형", "본문", "댓글", "첨부"]
    let options = ["대소문자 구분", "단어 단위 일치", "정규식"]
    func checkedFilters() -> [String] {
        header.filtersMenu().items.filter { $0.state == .on }.map(\.title)
    }
    input.setSelectedRange(caret)
    precondition(header.searchBar.frame.height == 24 && find.search.placeholderString == "모든 공간에서 찾기")
    precondition(header.filtersMenu().items.filter { !$0.isSeparatorItem }.map(\.title) == targets + options)
    precondition(checkedFilters() == ["모든 유형"] && header.clearFilters.isHidden)
    precondition(header.scopeMenu().item(withTitle: "모든 공간")?.state == .on)
    checkFindLayout(list.items[0])

    // Navigation opens the match, but the scope still refers to the document we started in.
    list.select(1)
    let destination = list.items[1].item.id.documentID
    precondition(destination != home)
    try await waitForFind { owner.currentID == destination }
    precondition(list.selectedRow == 1 && owner.window?.firstResponder === input && input.selectedRange() == caret)
    chooseFindItem(header.scopeMenu(), "현재 문서")
    try await waitForFind { list.items.count == 1 && find.searchTask == nil }
    precondition(list.selected?.item.id.documentID == home && owner.currentID == home)
    precondition(owner.window?.firstResponder === input && input.string == "발표" && input.selectedRange() == caret)
    precondition(find.search.placeholderString == "현재 문서에서 찾기" && header.currentOnly)

    input.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(2..<2))
    chooseFindItem(header.scopeMenu(), "모든 공간")
    chooseFindItem(header.filtersMenu(), "대소문자 구분")
    chooseFindItem(header.filtersMenu(), "댓글")
    header.pin.performClick(nil)
    owner.quickMove(nil)
    precondition(input.hasMarkedText() && header.currentOnly && checkedFilters() == ["모든 유형"])
    precondition(find.pins.isEmpty)
    input.insertText("", replacementRange: input.markedRange())

    for target in ["첨부", "댓글"] {
        chooseFindItem(header.filtersMenu(), target)
        try await waitForFind { list.items.isEmpty && find.searchTask == nil }
        precondition(checkedFilters() == [target] && !header.clearFilters.isHidden)
    }
    chooseFindItem(header.filtersMenu(), "본문")
    for title in options { chooseFindItem(header.filtersMenu(), title) }
    try await waitForFind { list.items.count == 1 && find.searchTask == nil }
    precondition(checkedFilters() == ["본문"] + options)
    precondition(!header.clearFilters.isHidden && header.bounds.contains(header.clearFilters.frame))
    checkFindControlsFit(header)
    precondition(header.clearFilters.title.contains("본문"))
    header.pin.performClick(nil)
    chooseFindItem(header.scopeMenu(), "모든 공간")
    try await waitForFind { list.items.count == 40 && find.searchTask == nil }
    precondition(find.pinIndex == nil && checkedFilters() == ["본문"] + options)
    header.clearFilters.performClick(nil)
    precondition(header.clearFilters.isHidden && checkedFilters() == ["모든 유형"])
    precondition(!header.currentOnly && input.string == "발표")

    find.restorePin(at: 0)
    try await waitForFind { list.items.count == 1 && find.searchTask == nil }
    precondition(header.currentOnly && checkedFilters() == ["본문"] + options)
    precondition(owner.currentID == home && owner.panel.isSearching)
    header.pin.performClick(nil)
    input.selectAll(nil)
    input.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(list.items.isEmpty && header.currentOnly && !header.clearFilters.isHidden)
    input.insertText("발표", replacementRange: NSRange(location: NSNotFound, length: 0))
    header.clearFilters.performClick(nil)
    precondition(header.currentOnly && input.string == "발표" && header.targetType == .all)
    chooseFindItem(header.scopeMenu(), "모든 공간")
    try await waitForFind { list.items.count == 40 && find.searchTask == nil }
    input.setSelectedRange(caret)
    owner.findInCurrentDocument(nil)
    try await waitForFind { list.items.count == 1 && find.searchTask == nil }
    precondition(header.currentOnly && input.selectedRange() == NSRange(0..<2))
    chooseFindItem(header.scopeMenu(), "모든 공간")
    try await waitForFind { list.items.count == 40 && find.searchTask == nil }
    precondition(find.pins.isEmpty && list.selectedRow == 0)
}

@MainActor
private func checkFindControlsFit(_ container: NSView) {
    let controls = container.subviews.filter { !$0.isHidden }
    for (index, control) in controls.enumerated() {
        precondition(container.bounds.contains(control.frame) && !control.frame.isEmpty)
        precondition(controls.prefix(index).allSatisfy { !$0.frame.intersects(control.frame) })
    }
}

@MainActor
private func checkFindLayout(_ hit: FindHit) {
    let header = FindHeader()
    let buttons = header.subviews.compactMap { $0 as? NSButton }
    let scope = buttons.first { $0.toolTip == "검색 범위" }!
    let filters = buttons.first { $0.toolTip == "검색 필터" }!
    let bar = header.searchBar
    let footer = FindFooter()
    for width in [SidebarColumn.minimumWidth, 214, 320] {
        header.currentOnly = false
        header.options = FindOptions()
        header.targetType = .all
        header.setFrameSize(NSSize(width: width, height: header.height))
        header.layoutSubtreeIfNeeded()
        checkFindControlsFit(header)
        checkFindField(header)
        precondition(bar.frame.minX == 10 && bar.frame.maxX == width - 10)
        precondition(scope.frame.minX == bar.frame.minX && filters.frame.maxX == bar.frame.maxX)
        precondition(scope.frame.midY == header.pin.frame.midY && header.pin.frame.midY == filters.frame.midY)
        if width == SidebarColumn.minimumWidth { precondition(scope.title == "모든 공간") }
        if width == 320 { precondition(scope.title == "모든 워크스페이스") }

        let fieldFrame = bar.frame
        header.currentOnly = true
        header.targetType = .body
        header.options = FindOptions(matchCase: true, wholeWord: true, regex: true)
        header.setFrameSize(NSSize(width: width, height: header.height))
        header.layoutSubtreeIfNeeded()
        checkFindControlsFit(header)
        checkFindField(header)
        precondition(bar.frame == fieldFrame && scope.title == "현재 문서")
        precondition(header.clearFilters.frame.minX == fieldFrame.minX && header.clearFilters.frame.width == fieldFrame.width)
        let summary = header.clearFilters.title
        precondition(summary.contains("본문") && summary.contains("정규식"))
        if width == SidebarColumn.minimumWidth { precondition(summary.contains("Aa")) }
        if width == 320 { precondition(summary.contains("대소문자 구분")) }

        footer.setFrameSize(NSSize(width: width, height: footer.height))
        footer.render(hasQuery: true, position: 9, total: 10, more: false, selected: hit, lost: false)
        footer.layoutSubtreeIfNeeded()
        checkFindControlsFit(footer)
        precondition(footer.count.frame.minX == fieldFrame.minX && footer.count.frame.midY == footer.path.frame.midY)
        precondition(footer.previous.frame.midX == header.pin.frame.midX && footer.next.frame.midX == filters.frame.midX)
        precondition(footer.path.frame.midY == footer.next.frame.midY && footer.next.frame.maxX == fieldFrame.maxX)
        let left = footer.path.frame.minX
        footer.render(hasQuery: true, position: 10, total: 10, more: false, selected: hit, lost: false)
        footer.layoutSubtreeIfNeeded()
        precondition(abs(footer.path.frame.minX - left) <= 1)
    }
    footer.setFrameSize(NSSize(width: SidebarColumn.minimumWidth, height: footer.height))
    footer.render(hasQuery: true, position: 10_000, total: 10_000, more: true, selected: hit, lost: false)
    footer.layoutSubtreeIfNeeded()
    checkFindControlsFit(footer)
    precondition(footer.count.stringValue == "10000/10000+")
    precondition(footer.count.frame.width >= footer.count.intrinsicContentSize.width)
    precondition(footer.path.title == hit.item.displayPath && footer.next.isEnabled)
    footer.render(hasQuery: true, position: 0, total: 9, more: false, selected: nil, lost: true)
    precondition(footer.count.stringValue == "–/9" && footer.path.isHidden)
    precondition(!footer.previous.isEnabled && footer.next.isEnabled)
}

@MainActor
private func checkFindField(_ header: FindHeader) {
    let bar = header.searchBar
    let search = header.search
    let button = search.clearButton
    let text = search.frame
    let clear = button.frame
    precondition(search.superview === bar && button.superview === bar && button.isHidden)
    precondition(!(search.cell is NSSearchFieldCell) && !bar.subviews.contains { $0 is NSImageView })
    precondition(text.minX > 0 && text.minX < FindLayout.icon && text.maxX <= clear.minX)
    precondition(abs(text.midY - bar.bounds.midY) <= 0.5 && clear.midY == bar.bounds.midY)
    precondition(clear.width == 24 && clear.height == 24 && clear.maxX == bar.bounds.maxX)
    let placeholder = search.placeholderString!
    let size = placeholder.size(withAttributes: [.font: search.font!])
    precondition(ceil(size.width) <= text.width && search.alignment == .left)
    search.stringValue = "검색"
    bar.layoutSubtreeIfNeeded()
    checkFindControlsFit(bar)
    precondition(!button.isHidden && search.frame == text && button.frame == clear)
    search.stringValue = ""
    precondition(button.isHidden)
}

@MainActor
func checkFindDocumentSwitch(_ owner: WorkspaceWindow, from home: String, to other: String) async throws {
    let find = owner.panel.find
    chooseFindItem(find.header.scopeMenu(), "현재 문서")
    try await waitForFind { find.list.items.count == 1 && find.list.selected?.item.id.documentID == home }
    try owner.openSidebarDocument(other, keepOpen: true)
    try await waitForFind { find.list.items.isEmpty && find.searchTask == nil }
    precondition(owner.currentID == other && find.search.stringValue == "발표 5")
    owner.hidePanel(.search)
    try owner.openSidebarDocument(home, keepOpen: true)
    owner.quickMove(nil)
    try await waitForFind { find.list.selected?.item.id.documentID == home }
    precondition(find.header.currentOnly && find.search.stringValue == "발표 5")
}
