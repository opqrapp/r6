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
    let star = leftTile.star
    func buttons() -> [NSButton] {
        root.layoutSubtreeIfNeeded()
        return path.subviews.compactMap { $0 as? NSButton }
            .filter { !$0.isHidden && $0 !== path.root }.sorted { $0.frame.minX < $1.frame.minX }
    }
    func hit(_ view: NSView) -> NSView? {
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return root.hitTest(view.convert(center, to: root.superview))
    }
    func checkedPathCenter(_ tile: PaneTile, editor: OutlineEditor) -> CGFloat {
        let host = owner.paneView
        let bar = tile.tabBar
        let path = tile.header.breadcrumb!
        let tabBottom = host.convert(bar.bounds, from: bar).maxY
        let center = host.convert(path.bounds, from: path).midY
        let textTop = host.convert(editor.textContainerOrigin, from: editor).y
        precondition(abs(center - tabBottom - 17) <= 0.5)
        precondition(abs(textTop - center - 17) <= 0.5)
        return center
    }
    precondition(buttons().isEmpty && header.title.stringValue.isEmpty && header.toolTip == doc.name)
    let headerHeight = header.frame.height
    precondition(path.root.isHidden && hit(path.root) === header)
    precondition(hit(star) === star && hit(header.title) === header)
    let activeColor = selectedTabColor(in: leftTile)
    precondition(activeColor.alphaComponent == 1)
    left.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let top = left.visibleRows().first!
    owner.saves.failures[doc.id] = WorkspaceIssue("저장 실패 검사")
    owner.paneView.refreshNavigation()
    root.layoutSubtreeIfNeeded()
    precondition(path.root.isHidden && header.title.frame.minX == path.bounds.minX)
    precondition(header.title.stringValue == "저장 실패" && header.toolTip == "저장 실패 · 여행 노트")
    owner.saves.failures[doc.id] = nil
    owner.paneView.refreshNavigation()
    precondition(header.title.stringValue.isEmpty && header.toolTip == doc.name)
    precondition(star.toolTip == "여행 노트 문서를 즐겨찾기에 추가")
    star.performClick(nil)
    precondition(star.toolTip == "여행 노트 문서를 즐겨찾기에서 제거")
    try left.navigate(to: rows[3].id)
    left.setSelectedRange(NSRange(location: left.lines[1].start, length: 0))
    precondition(header.title.stringValue == "둘째 날" && left.workspaceRowID == rows[4].id)
    precondition(header.toolTip == "여행 노트 › 일본 › 교토 여행 › 일정 › 둘째 날")
    let ancestors = buttons()
    let singleCenter = checkedPathCenter(leftTile, editor: left)
    precondition(!path.root.isHidden && path.root.image != nil && header.frame.height == headerHeight)
    precondition(path.root.isEnabled && hit(path.root) === path.root)
    let rootX = left.convert(path.root.bounds, from: path.root).midX
    precondition(top.depth == 0 && abs(rootX - top.handle.midX) <= 0.5)
    precondition(path.root.toolTip == "여행 노트 전체 보기" && path.root.accessibilityLabel() == path.root.toolTip)
    precondition(ancestors.map(\.title) == ["일본", "교토 여행", "일정"])
    precondition(ancestors[0].frame.minX > path.root.frame.maxX)
    precondition(header.title.frame.maxX == path.bounds.maxX)
    precondition(header.title.frame.width > header.title.intrinsicContentSize.width)
    for button in ancestors {
        precondition(hit(button) === button && button.frame.maxX <= header.title.frame.minX)
    }
    precondition(star.toolTip == "둘째 날 가지를 즐겨찾기에 추가")
    star.performClick(nil)
    precondition(owner.navigation.pins == [.document(doc.id), .branch(rows[3].id)])
    precondition(star.toolTip == "둘째 날 가지를 즐겨찾기에서 제거")
    precondition(owner.panel.list.items.map(\.target) == owner.navigation.pins)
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
    precondition(!path.root.isHidden && other.root.isHidden)
    let inactiveColor = selectedTabColor(in: leftTile)
    precondition(inactiveColor.alphaComponent == 1 && inactiveColor != activeColor)
    precondition(selectedTabColor(in: rightTile) == activeColor)
    let secondRows = try store.load(second.id).rows
    try right.navigate(to: secondRows[3].id)
    precondition(!path.root.isHidden && !other.root.isHidden)
    root.layoutSubtreeIfNeeded()
    let leftCenter = checkedPathCenter(leftTile, editor: left)
    let rightCenter = checkedPathCenter(rightTile, editor: right)
    precondition(leftCenter == singleCenter && rightCenter == leftCenter)
    precondition(star.toolTip == "둘째 날 가지를 즐겨찾기에서 제거")
    precondition(rightTile.star.toolTip == "둘째 날 가지를 즐겨찾기에 추가")
    buttons().last!.performClick(nil)
    precondition(owner.editor === left && window.firstResponder === left)
    precondition(selectedTabColor(in: leftTile) == activeColor)
    precondition(selectedTabColor(in: rightTile) == inactiveColor)
    precondition(left.focusID != nil && left.workspaceRowID == rows[3].id)
    precondition(header.title.stringValue == "일정" && right.focusedWorkspaceRow == secondRows[3])
    precondition(star.toolTip == "일정 가지를 즐겨찾기에 추가")
    rightTile.star.performClick(nil)
    precondition(owner.editor === right && owner.navigation.pins.last == .branch(secondRows[3].id))
    precondition(rightTile.star.toolTip == "둘째 날 가지를 즐겨찾기에서 제거")
    precondition(star.toolTip == "일정 가지를 즐겨찾기에 추가")
    rightTile.star.performClick(nil)
    precondition(owner.navigation.pins == [.document(doc.id), .branch(rows[3].id)])
    path.root.performClick(nil)
    precondition(window.firstResponder === left && left.focusID == nil && left.workspaceRowID == rows[0].id)
    precondition(path.root.isHidden && buttons().isEmpty && header.title.stringValue.isEmpty)
    precondition(header.frame.height == headerHeight && hit(path.root) === header)
    precondition(right.focusedWorkspaceRow == secondRows[3] && !other.root.isHidden)
    precondition(star.toolTip == "여행 노트 문서를 즐겨찾기에서 제거")
    precondition(!owner.current!.dirty)

    // Editing the first document must not rename the second pane's ancestors.
    left.insertText("봄 ", replacementRange: NSRange(location: 0, length: 0))
    try owner.saveCurrent()
    root.layoutSubtreeIfNeeded()
    precondition(other.ancestorMenu().items.isEmpty)
    let original = other.frame
    let originalRoot = other.root.frame
    other.setFrameSize(CGSize(width: PaneLayout.minimumSize.width - 105, height: original.height))
    other.layoutSubtreeIfNeeded()
    let compact = other.subviews.compactMap { $0 as? NSButton }
        .filter { !$0.isHidden && $0 !== other.root }.sorted { $0.frame.minX < $1.frame.minX }
    precondition(!other.root.isHidden && other.root.frame == originalRoot)
    precondition(compact.map(\.title) == ["…", "일정"])
    let menu = other.ancestorMenu()
    precondition(menu.items.map(\.title) == ["일본", "교토 여행"])
    menu.performActionForItem(at: 0)
    precondition(owner.editor === right && right.focusedWorkspaceRow?.id == secondRows[0].id)
    precondition(left.focusID == nil && right.workspaceRowID == secondRows[1].id)
    other.frame = original
    precondition(!other.root.isHidden && path.root.isHidden)
    other.root.performClick(nil)
    precondition(other.root.isHidden && path.root.isHidden && right.focusID == nil)
    try checkCodeBelowPath(owner, in: store)
    print("패널별 경로 정렬·활성 탭 배경·경로 이동·축약 메뉴·즐겨찾기 대상과 상태 갱신 통과")
}

@MainActor
private func checkCodeBelowPath(_ owner: WorkspaceWindow, in store: WorkspaceStore) throws {
    let title = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "예제")])
    let code = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code),
                                                .init(type: .text, text: "let x = 1")])
    let doc = try store.create(.document, name: "코드", parent: nil, rows: [title, code])
    try owner.openDocument(doc.id)
    let editor = owner.editor!
    editor.allowsMotion = false
    let inset = editor.textContainerOrigin.y
    try editor.navigate(to: code.id)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let row = editor.visibleRows().first!
    precondition(row.languageButton!.minY >= inset && row.codeCopyButton!.minY >= inset)
    editor.goHome(nil)
    precondition(editor.textContainerOrigin.y == inset)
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
