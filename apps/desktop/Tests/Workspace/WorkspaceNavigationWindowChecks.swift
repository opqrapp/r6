import AppKit

@MainActor
func clearNavigationHistory(_ store: WorkspaceStore) {
    for prefix in ["r6.document.", "r6.caret.", "r6.pins.", "r6.recent."] {
        UserDefaults.standard.removeObject(forKey: prefix + store.id)
    }
}

@MainActor
func checkWorkspaceNavigationWindow() throws {
    try checkWorkspaceExplorerMenus()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try checkQuickMoveResize(directory)
    let url = directory.appendingPathComponent("출시.r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let folder = try store.create(.folder, name: "회의", parent: nil)
    let rows = [(0, "안건"), (1, "결정"), (2, "배송비")].map {
        WorkspaceRow(depth: $0.0, content: [.init(type: .text, text: $0.1)])
    }
    let a = try store.create(.document, name: "회의록", parent: folder.id, rows: rows)
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "결정")])
    let b = try store.create(.document, name: "후속 작업", parent: nil, rows: [other])
    let controller = WorkspaceWindow(store: store)
    let window = controller.window!
    defer { window.close() }
    try controller.start()
    window.setContentSize(NSSize(width: 630, height: 340))
    window.contentView?.layoutSubtreeIfNeeded()
    let panel = controller.panel
    let list = panel.list
    let sidebar = controller.sidebar
    let scroll = sidebar.subviews.compactMap { $0 as? NSScrollView }.first!
    let tree = scroll.documentView as! NSOutlineView
    precondition(panel.pins.isEmpty && list.mode == .pins)
    checkPinHeader(controller)
    try controller.openDocument(a.id)
    let editor = controller.editor!
    editor.allowsMotion = false
    try editor.navigate(to: rows[1].id)
    controller.toggleCurrentPin(nil)
    try controller.openDocument(b.id)
    controller.toggleBranchPin(nil)
    controller.toggleCurrentPin(nil)
    let first = SidebarTarget.branch(rows[1].id)
    let second = SidebarTarget.branch(other.id)
    precondition(panel.pins.map(\.target) == [first, second, .document(b.id)])
    precondition(panel.pins.map(\.pinSubtitle) == [a.name, b.name, nil])
    checkPinOrder(list)
    precondition(controller.navigation.pins == [second, first, .document(b.id)])
    let before = try store.entries()
    precondition(before.first { $0.id == a.id } == a)
    tree.collapseItem(tree.item(atRow: 0))
    let origin = scroll.documentVisibleRect.origin
    list.activate(1)
    checkNavigationRail(controller)
    precondition(controller.editor === editor && controller.currentTarget == first)
    precondition(tree.numberOfRows == 2 && tree.selectedRow == -1 && scroll.documentVisibleRect.origin == origin)
    precondition(sidebar.selection?.id == a.id && sidebar.selection?.parent == folder.id)
    checkQuickMove(controller, to: [second, first])
    precondition(controller.currentTarget == first && tree.numberOfRows == 2)
    controller.revealCurrentDocument(nil)
    precondition(controller.sidebarItem?.isCollapsed == false && tree.numberOfRows == 3)
    precondition(sidebar.shortcutDocument == nil && sidebar.selection?.id == a.id)
    let drag = SidebarDrag()
    drag.draggingSource = tree
    drag.draggingDestinationWindow = window
    defer { drag.draggingPasteboard.releaseGlobally() }
    let source = tree.item(atRow: tree.selectedRow)!
    let writer = sidebar.outlineView(tree, pasteboardWriterForItem: source)!
    precondition(drag.draggingPasteboard.writeObjects([writer]))
    precondition(sidebar.acceptsRootDrop(drag) && sidebar.dropAtRoot(drag))
    let moved = try store.entries()
    precondition(moved.first { $0.id == a.id }?.parent == nil && panel.pins[1].path == a.name)
    let rect = tree.rect(ofRow: 0)
    drag.draggingLocation = tree.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    precondition(sidebar.outlineView(tree, validateDrop: drag, proposedItem: nil, proposedChildIndex: 0) == .move)
    precondition(sidebar.outlineView(tree, acceptDrop: drag, item: tree.item(atRow: 0),
                                     childIndex: NSOutlineViewDropOnItemIndex))
    let returned = try store.entries()
    precondition(returned.first { $0.id == a.id }?.parent == folder.id && panel.pins[1].path == "회의  ›  회의록")
    try controller.transferBranch(to: b, copy: false)
    precondition(panel.pins[1].documentID == b.id && panel.pins[1].path == b.name)
    list.activate(1)
    let local = controller.editor!
    local.allowsMotion = false
    precondition(local.focusedWorkspaceRow?.id == rows[1].id)
    local.insertText("최종 ", replacementRange: NSRange(location: NSNotFound, length: 0))
    try controller.saveCurrent()
    precondition(panel.pins[1].title == "최종 결정")
    local.undo(nil)
    try controller.saveCurrent()
    precondition(panel.pins[1].title == "결정")
    let restored = WorkspaceWindow(store: store)
    defer { restored.window?.close() }
    try restored.start()
    precondition(restored.panel.pins == panel.pins && restored.currentID == b.id)

    controller.togglePin(.document(a.id))
    let external = try WorkspaceStore(url: url, create: false)
    let latest = try external.load(b.id)
    var concurrent = latest.rows
    concurrent[0].content = [.init(type: .text, text: "외부에서 변경")]
    _ = try external.save(b.id, revision: latest.revision, rows: concurrent)
    local.insertText("초안", replacementRange: NSRange(location: NSNotFound, length: 0))
    let selection = local.selectedRange()
    do {
        try controller.openDestination(panel.pins.last!)
        preconditionFailure("저장 실패 후 바로가기를 열었습니다.")
    } catch WorkspaceStoreError.conflict {}
    precondition(controller.editor === local && local.string.contains("초안") && local.selectedRange() == selection)
    precondition(window.isDocumentEdited && controller.currentID == b.id && controller.currentTarget == first)
    print("사이드바 아이콘 전환, 바로가기 순서와 원본 보존, 패널 복귀, 한글 검색, 가지 이동과 저장 충돌 통과")
}

@MainActor
private func checkNavigationRail(_ controller: WorkspaceWindow) {
    let window = controller.window!
    let rail = controller.rail
    let panel = controller.panel
    let buttons = [rail.explorer, rail.search, rail.organizations]
    precondition(rail.subviews.filter { $0 is NSButton }.count == buttons.count)
    precondition(rail.organizations.image != nil && !rail.organizations.isEnabled)
    let selection = controller.editor!.selectedRange()
    func checkActive(_ active: NSButton?) {
        window.contentView?.layoutSubtreeIfNeeded()
        precondition(controller.sidebarItem?.isCollapsed == (active == nil))
        for button in buttons {
            precondition(button.state == (button === active ? .on : .off))
            precondition(!button.isHiddenOrHasHiddenAncestor && !button.visibleRect.isEmpty)
        }
    }

    checkActive(rail.explorer)
    let frames = buttons.map { $0.convert($0.bounds, to: nil) }
    precondition(frames[0].minY >= frames[1].maxY && frames[1].minY >= frames[2].maxY)
    precondition(rail.convert(rail.bounds, to: nil).maxX <= panel.convert(panel.bounds, to: nil).minX)
    let width = controller.detail.bounds.width
    rail.explorer.performClick(nil)
    checkActive(nil)
    precondition(controller.detail.bounds.width > width)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    rail.search.performClick(nil)
    checkActive(rail.search)
    precondition(panel.isSearching && !panel.search.isHidden && panel.search.currentEditor() === panel.search.input)
    rail.search.performClick(nil)
    checkActive(nil)
    precondition(panel.search.isHidden && window.firstResponder === controller.editor)
    controller.quickMove(nil)
    checkActive(rail.search)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    precondition(panel.list.mode == .pins && panel.search.isHidden && !controller.temporarilyRevealed)
    precondition(!panel.tree.isHidden && controller.editor?.selectedRange() == selection)
}

@MainActor
private func checkPinHeader(_ controller: WorkspaceWindow) {
    let panel = controller.panel
    let header = panel.subviews.compactMap { $0 as? NSButton }.first { $0.title == "바로가기" }!
    let arrow = panel.subviews.compactMap { $0 as? NSImageView }.first!
    let hint = panel.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("별표") }!
    let frame = header.frame
    let point = NSPoint(x: arrow.frame.midX, y: arrow.frame.midY)
    let selected = panel.tree.selection
    let editor = controller.editor
    precondition(!header.isHidden && !arrow.isHidden && !hint.isHidden && panel.search.isHidden)
    precondition(panel.bounds.maxX - point.x == SidebarTree.disclosureInset)
    precondition(panel.hitTest(panel.convert(point, to: panel.superview)) === header)
    header.performClick(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(hint.isHidden && !header.isHidden && header.frame == frame)
    controller.toggleCurrentPin(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(!panel.list.isHiddenOrHasHiddenAncestor && hint.isHidden && header.frame == frame)
    header.performClick(nil)
    precondition(panel.list.isHiddenOrHasHiddenAncestor && !panel.tree.isHidden)
    controller.quickMove(nil)
    precondition(arrow.isHidden && hint.isHidden)
    panel.cancel()
    precondition(!arrow.isHidden && panel.list.isHiddenOrHasHiddenAncestor)
    header.performClick(nil)
    controller.toggleCurrentPin(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(panel.pins.isEmpty && !header.isHidden && !hint.isHidden && header.frame == frame)
    precondition(panel.tree.selection == selected && controller.editor === editor)

    let many = (0..<20).map { index in
        let id = String(index)
        return SidebarDestination(target: .document(id), documentID: id, title: "문서 " + id, path: "")
    }
    panel.update(many)
    panel.render()
    panel.layoutSubtreeIfNeeded()
    panel.list.scrollRowToVisible(many.count - 1)
    precondition(panel.list.visibleRect.minY > 0 && header.frame == frame && !header.isHidden)
    controller.updateNavigation()
    panel.layoutSubtreeIfNeeded()
}

@MainActor
private func checkPinOrder(_ list: NavigationList) {
    let validate = #selector(NSTableViewDataSource.tableView(_:validateDrop:proposedRow:proposedDropOperation:))
    precondition(list.responds(to: validate))
    let info = SidebarDrag()
    info.draggingSource = list
    info.draggingDestinationWindow = list.window
    defer { info.draggingPasteboard.releaseGlobally() }
    let writer = list.tableView(list, pasteboardWriterForRow: 0)!
    precondition(info.draggingPasteboard.writeObjects([writer]))
    precondition(info.draggingPasteboard.availableType(from: list.registeredDraggedTypes) != nil)
    precondition(list.tableView(list, validateDrop: info, proposedRow: 1, proposedDropOperation: .above).isEmpty)
    precondition(list.tableView(list, validateDrop: info, proposedRow: 2, proposedDropOperation: .above) == .move)
    precondition(list.tableView(list, acceptDrop: info, row: 2, dropOperation: .above))
    precondition(list.selectedRow == 1)
}

@MainActor
private func checkQuickMove(_ controller: WorkspaceWindow, to targets: [SidebarTarget]) {
    let panel = controller.panel
    let search = panel.search
    controller.toggleNavigation(nil)
    precondition(controller.sidebarItem?.isCollapsed == true)
    controller.quickMove(nil)
    precondition(controller.sidebarItem?.isCollapsed == false && panel.isSearching)
    precondition(panel.list.items.map(\.title) == ["회의록", "후속 작업"])
    precondition(panel.list.tableView(panel.list, pasteboardWriterForRow: 0) == nil)
    let field = search.currentEditor() as! NSTextView
    precondition(field === search.input)
    let here = NSRange(location: NSNotFound, length: 0)
    field.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
        precondition(!search.control(search, textView: field, doCommandBy: selector))
    }
    precondition(field.hasMarkedText() && panel.isSearching)
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: controller.window!.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    field.keyDown(with: escape)
    precondition(panel.isSearching && !field.hasMarkedText() && field.string.isEmpty)
    field.selectAll(nil)
    field.setMarkedText("결", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: controller.window!.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    field.keyDown(with: enter)
    precondition(panel.isSearching && !field.hasMarkedText() && field.string == "결")
    precondition(panel.list.items.map(\.target) == targets)
    field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!panel.isSearching && controller.sidebarItem?.isCollapsed == true)
    precondition(controller.rail.search.state == .off && search.isHidden)
    controller.quickMove(nil)
    let input = search.currentEditor() as! NSTextView
    precondition(input.string.isEmpty)
    input.insertText("결정", replacementRange: here)
    precondition(panel.list.items.map(\.target) == targets)
    precondition(panel.list.items.map(\.path) == ["후속 작업", "회의  ›  회의록"])
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(panel.list.selectedRow == 1)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(!panel.isSearching && controller.sidebarItem?.isCollapsed == true)
    precondition(controller.window?.firstResponder === controller.editor)
}

@MainActor
private func checkQuickMoveResize(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "검색.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let entries = try (1...20).map { try store.create(.document, name: "문서 \($0)", parent: nil) }
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    split.setPosition(250, ofDividerAt: 0)
    owner.quickMove(nil)
    let input = owner.panel.search.input
    let list = owner.panel.list
    input.insertText("문서", replacementRange: NSRange(location: NSNotFound, length: 0))
    let last = entries.count - 1
    list.select(last)
    let rect = list.rect(ofRow: last)
    precondition(list.visibleRect.intersects(rect))
    window.setContentSize(NSSize(width: 900, height: 450))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.visibleRect.intersects(rect))
    split.setPosition(210, ofDividerAt: 0)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.selectedRow == last)
    let added = try store.create(.document, name: "문서 0", parent: nil)
    try owner.refreshRemote([added.id])
    precondition(list.items[list.selectedRow].documentID == entries.last?.id)
    list.scrollRowToVisible(0)
    window.setContentSize(NSSize(width: 900, height: 340))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(list.visibleRect.intersects(list.rect(ofRow: 0)) && !list.visibleRect.intersects(rect))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.currentID == entries.last?.id)

    // Losing the selected result during sync must not redirect Return to a different document.
    owner.quickMove(nil)
    input.insertText("문서", replacementRange: NSRange(location: NSNotFound, length: 0))
    let removed = entries[1].id
    list.select(list.items.firstIndex { $0.documentID == removed }!)
    try store.update(removed, name: "기록", parent: nil)
    try owner.refreshRemote([removed])
    precondition(list.selectedRow == -1)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.panel.isSearching && owner.currentID == entries.last?.id)
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.currentID == added.id)
}
