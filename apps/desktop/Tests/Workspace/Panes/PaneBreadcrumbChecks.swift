import AppKit

@MainActor
func checkPaneBreadcrumbs() throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let rows = ["일본", "교토 여행", "일정", "둘째 날", "오전"].enumerated().map {
        WorkspaceRow(depth: $0.offset, content: [.init(type: .text, text: $0.element)])
    }
    let doc = try store.create(.document, name: "여행 노트", parent: nil, rows: rows)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    let root = window.contentView!
    window.setContentSize(CGSize(width: 1_220, height: 680))
    root.layoutSubtreeIfNeeded()
    let a = owner.paneLayout.activePane!
    let left = owner.editor!
    left.allowsMotion = false
    let leftTile = owner.paneView.tiles[a]!
    let header = leftTile.header
    let path = header.breadcrumb!
    func buttons() -> [NSButton] {
        root.layoutSubtreeIfNeeded()
        return path.subviews.compactMap { $0 as? NSButton }
            .filter { !$0.isHidden && $0 !== path.star }.sorted { $0.frame.minX < $1.frame.minX }
    }
    func hit(_ view: NSView) -> NSView? {
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return root.hitTest(view.convert(center, to: root.superview))
    }
    precondition(buttons().isEmpty && header.title.stringValue == doc.name)
    precondition(hit(path.star) === path.star && hit(header.title) === header)
    let activeColor = selectedTabColor(in: leftTile)
    precondition(activeColor.alphaComponent == 1)
    left.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let top = left.visibleRows().first!
    let starX = left.convert(path.star.bounds, from: path.star).midX
    precondition(top.depth == 0 && abs(starX - top.handle.midX) <= 0.5)
    // A borderless label draws its text two points inside its frame.
    let titleX = left.convert(header.title.bounds, from: header.title).minX + 2
    precondition(abs(titleX - top.contentLeft) <= 0.5)
    owner.toggleCurrentPin(nil)
    precondition(path.star.toolTip == "여행 노트 문서를 즐겨찾기에서 제거")
    try left.navigate(to: rows[3].id)
    left.setSelectedRange(NSRange(location: left.lines[1].start, length: 0))
    precondition(header.title.stringValue == "둘째 날" && left.workspaceRowID == rows[4].id)
    precondition(header.toolTip == "여행 노트 › 일본 › 교토 여행 › 일정 › 둘째 날")
    let ancestors = buttons()
    precondition(ancestors.map(\.title) == [doc.name, "일본", "교토 여행", "일정"])
    let link = ancestors[0]
    let width = (link.title as NSString).size(withAttributes: [.font: link.font!]).width
    let linkX = left.convert(link.bounds, from: link).midX - width / 2
    precondition(link.alignment == .center && abs(linkX - top.contentLeft) <= 0.5)
    precondition(header.title.frame.maxX == path.bounds.maxX)
    precondition(header.title.frame.width > header.title.intrinsicContentSize.width)
    for button in ancestors {
        precondition(hit(button) === button && button.frame.maxX <= header.title.frame.minX)
    }
    precondition(path.star.toolTip == "둘째 날 가지를 즐겨찾기에 추가")
    path.star.performClick(nil)
    precondition(owner.navigation.pins == [.document(doc.id), .branch(rows[3].id)])
    precondition(owner.panel.favorites.toggle.toolTip == "즐겨찾기에서 제거")
    let second = try store.create(.document, name: "비교 자료", parent: nil, rows: rows.map {
        WorkspaceRow(depth: $0.depth, content: $0.content)
    })
    try owner.refresh()
    try owner.openInPane(second.id, at: a, direction: .right)
    let b = owner.paneLayout.activePane!
    let right = owner.editor!
    right.allowsMotion = false
    let rightTile = owner.paneView.tiles[b]!
    let other = rightTile.header.breadcrumb!
    let inactiveColor = selectedTabColor(in: leftTile)
    precondition(inactiveColor.alphaComponent == 1 && inactiveColor != activeColor)
    precondition(selectedTabColor(in: rightTile) == activeColor)
    let secondRows = try store.load(second.id).rows
    try right.navigate(to: secondRows[3].id)
    precondition(other.star.toolTip == "둘째 날 가지를 즐겨찾기에 추가")
    precondition(path.star.toolTip == "둘째 날 가지를 즐겨찾기에서 제거")
    buttons().last!.performClick(nil)
    precondition(owner.editor === left && window.firstResponder === left)
    precondition(selectedTabColor(in: leftTile) == activeColor)
    precondition(selectedTabColor(in: rightTile) == inactiveColor)
    precondition(left.focusID != nil && left.workspaceRowID == rows[3].id)
    precondition(header.title.stringValue == "일정" && right.focusedWorkspaceRow == secondRows[3])
    other.star.performClick(nil)
    precondition(owner.editor === right && owner.navigation.pins.last == .branch(secondRows[3].id))
    precondition(path.star.toolTip == "일정 가지를 즐겨찾기에 추가")
    precondition(other.star.toolTip == "둘째 날 가지를 즐겨찾기에서 제거")
    buttons().first!.performClick(nil)
    precondition(left.focusID == nil && right.focusedWorkspaceRow == secondRows[3])
    precondition(path.star.toolTip == "여행 노트 문서를 즐겨찾기에서 제거")
    precondition(!owner.current!.dirty)

    // Editing the first document must not rename the second pane's ancestors.
    left.insertText("봄 ", replacementRange: NSRange(location: 0, length: 0))
    try owner.saveCurrent()
    root.layoutSubtreeIfNeeded()
    precondition(other.ancestorMenu().items.isEmpty)
    let original = other.frame
    other.setFrameSize(CGSize(width: PaneLayout.minimumSize.width - 105, height: original.height))
    other.layoutSubtreeIfNeeded()
    let compact = other.subviews.compactMap { $0 as? NSButton }
        .filter { !$0.isHidden && $0 !== other.star }.sorted { $0.frame.minX < $1.frame.minX }
    precondition(compact.map(\.title) == ["…", "일정"])
    let menu = other.ancestorMenu()
    precondition(menu.items.map(\.title) == ["비교 자료 전체", "일본", "교토 여행"])
    menu.performActionForItem(at: 1)
    precondition(owner.editor === right && right.focusedWorkspaceRow?.id == secondRows[0].id)
    precondition(left.focusID == nil && right.workspaceRowID == secondRows[1].id)
    other.frame = original
    print("패널별 경로 정렬·활성 탭 배경·경로 이동·축약 메뉴·즐겨찾기 대상과 상태 갱신 통과")
}

@MainActor
private func selectedTabColor(in tile: PaneTile) -> NSColor {
    // The empty margin should stay the same color from the path into the editor.
    let path = tile.header.frame
    let strip = CGRect(x: 8, y: path.midY, width: 1, height: path.height / 2 + 4)
    let image = tile.bitmapImageRepForCachingDisplay(in: strip)!
    tile.cacheDisplay(in: strip, to: image)
    let paper = image.colorAt(x: 0, y: 0)!
    precondition((1..<image.pixelsHigh).allSatisfy { image.colorAt(x: 0, y: $0) == paper })
    let tab = tile.tabBar.tabs.values.first { $0.isAccessibilitySelected() }!
    let point = CGRect(x: 3, y: floor(tab.bounds.midY), width: 1, height: 1)
    let background = tab.bitmapImageRepForCachingDisplay(in: point)!
    tab.cacheDisplay(in: point, to: background)
    return background.colorAt(x: 0, y: 0)!
}
