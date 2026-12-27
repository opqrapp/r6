import AppKit

@MainActor
func checkPaneTabLabels() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let product = try store.create(.folder, name: "제품", parent: nil)
    let sales = try store.create(.folder, name: "영업", parent: nil)
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "안건")]),
                WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가격")])]
    let a = try store.create(.document, name: "회의록", parent: product.id, rows: rows)
    let b = try store.create(.document, name: a.name, parent: sales.id)
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.setContentSize(CGSize(width: 1_260, height: 760))
    window.contentView?.layoutSubtreeIfNeeded()
    try owner.openSidebarDocument(a.id, keepOpen: false)
    let first = owner.paneLayout.activeTab!
    let header = owner.paneView.tabs[first.id]!
    precondition(header.toolTip == owner.path(a) + " · 임시 탭")
    precondition(header.accessibilityLabel()?.contains("임시 탭") == true)
    precondition(CTFontGetMatrix(header.title.font!).c > 0)
    checkAppFont(header.title.font, size: 13, hangul: "NanumSquareNeo-cBd")
    let editor = owner.editor!
    func clickTitle(_ count: Int) {
        let point = header.convert(CGPoint(x: 20, y: 16), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: count, pressure: 1)!
        }
        header.mouseDown(with: event(.leftMouseDown))
        header.mouseUp(with: event(.leftMouseUp))
    }
    clickTitle(1)
    precondition(owner.paneLayout.previewTabID == first.id)
    clickTitle(2)
    precondition(owner.paneLayout.previewTabID == nil && owner.paneLayout.activeTab?.id == first.id)
    precondition(owner.editor === editor && CTFontGetMatrix(header.title.font!).c == 0)
    precondition(header.accessibilityLabel()?.contains("임시 탭") == false)
    precondition(header.title.stringValue == a.name && header.toolTip == owner.path(a))
    owner.editor!.allowsMotion = false
    owner.editor!.focus(on: 1)
    precondition(header.title.lineBreakMode == .byTruncatingHead)
    precondition(header.title.stringValue.hasSuffix(" › 가격"))

    // Two views of one document share the branch text without creating a name collision.
    try owner.openPaneTab(a.id)
    let copy = owner.paneView.tabs[owner.paneLayout.activeTab!.id]!
    owner.editor!.insertText("판매 ", replacementRange: NSRange(location: 0, length: 0))
    try owner.saveCurrent()
    for view in [header, copy] {
        precondition(view.title.stringValue == "회의록 › 판매 가격")
        precondition(view.accessibilityLabel()?.contains(owner.path(a) + " › 판매 가격") == true)
    }

    try owner.openPaneTab(b.id)
    let other = owner.paneView.tabs[owner.paneLayout.activeTab!.id]!
    precondition(header.title.stringValue.hasPrefix(product.name))
    precondition(header.title.lineBreakMode == .byTruncatingMiddle)
    precondition(other.title.stringValue.hasPrefix(sales.name))
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: 1)!
    let menu = header.menu(for: click)
    checkAppFont(menu?.font, size: NSFont.systemFontSize, hangul: "NanumSquareNeo-bRg")
    precondition(menu?.items.contains { $0.title.contains("번 탭으로 이동") } == true)
    precondition(owner.paneLayout.activeTab?.id == first.id)
    window.contentView?.layoutSubtreeIfNeeded()
    let singleTitle = header.title.stringValue
    let singleFrame = header.title.frame

    // Panel counts belong in the tooltip and accessibility label without taking title space.
    try owner.openInPane(b.id, at: first.active, direction: .right)
    let second = owner.paneLayout.activePane!
    precondition(header.toolTip?.contains("패널 2개") == true)
    owner.performPaneAction(.split(second, .down))
    owner.performPaneAction(.zoom(first.active))
    precondition(owner.currentID == a.id && owner.paneView.tiles[second]?.isHidden == true)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(header.title.stringValue == singleTitle && header.title.frame == singleFrame)
    precondition(header.accessibilityLabel()?.contains("패널 3개") == true)

    // Zooming A hides B's editors, but a failed save in B must still mark their tab.
    owner.saves.failures[b.id] = WorkspaceIssue("저장 실패 검사")
    owner.updateStatus()
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(header.toolTip?.contains("패널 3개") == true)
    precondition(header.accessibilityLabel()?.contains("저장 실패") == true)
    precondition(other.toolTip?.contains("저장 실패") == true && copy.toolTip?.contains("저장 실패") == false)
    precondition(header.title.stringValue == singleTitle && header.title.frame == singleFrame)
    owner.saves.failures[b.id] = nil
    owner.updateStatus()
    precondition(header.toolTip?.contains("저장 실패") == false)
    precondition(owner.paneLayout.activeTab?.zoomed == first.active)

    let layout = owner.paneLayout
    let splitMenu = header.menu(for: click)!
    let detach = splitMenu.indexOfItem(withTitle: "탭을 새 창으로 이동")
    precondition(detach >= 0 && owner.validateMenuItem(splitMenu.items[detach]))
    splitMenu.performActionForItem(at: detach)
    let child = owner.detachedWindows.first!
    precondition(child.paneLayout.activeTab == layout.activeTab && child.editor === editor)
    let rejoin = child.paneView.tabs[first.id]!.menu(for: click)!
    rejoin.update()
    let attach = rejoin.indexOfItem(withTitle: "탭을 주 창으로 이동")
    precondition(attach >= 0)
    rejoin.performActionForItem(at: attach)
    precondition(owner.detachedWindows.isEmpty && owner.paneLayout.activeTab == layout.activeTab)
}
