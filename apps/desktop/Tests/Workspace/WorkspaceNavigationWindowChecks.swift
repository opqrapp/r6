import AppKit

@MainActor
func clearNavigationHistory(_ store: WorkspaceStore) {
    for prefix in ["r6.document.", "r6.panes.1.", "r6.caret.", "r6.pins.", "r6.recent."] {
        UserDefaults.standard.removeObject(forKey: prefix + store.id)
    }
}

@MainActor
func checkWorkspaceNavigationWindow() async throws {
    let defaults = UserDefaults.standard
    let keys = ["r6.explorer.pinsOpen", "r6.explorer.pinsFirst", "r6.explorer.pinHeight", "r6.explorer.treeClosed"]
    let saved = keys.map { defaults.object(forKey: $0) }
    for key in keys { defaults.removeObject(forKey: key) }
    defer {
        for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
    }
    try checkWorkspaceExplorerMenus()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try await checkEntryNameEditing(directory)
    try await checkFindPanel(directory)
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
    precondition(panel.pins.isEmpty && panel.mode == .pins)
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
    let preview = controller.paneLayout.previewTabID
    precondition(preview != nil && list.doubleAction != nil)
    list.activate(1)
    precondition(controller.paneLayout.previewTabID == preview && controller.paneLayout.tabs.count == 1)
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    panel.activate(panel.pins[1], keepOpen: true)
    precondition(controller.paneLayout.previewTabID == nil && controller.paneLayout.activeTab?.id == preview)
    precondition(editor.selectedRange().location == 1 && controller.paneLayout.tabs.count == 1)
    checkNavigationRail(controller)
    precondition(controller.editor === editor && controller.currentTarget == first)
    precondition(tree.numberOfRows == 2 && tree.selectedRow == -1 && scroll.documentVisibleRect.origin == origin)
    precondition(sidebar.selection?.id == a.id && sidebar.selection?.parent == folder.id)
    try await checkQuickMove(controller)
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
    checkExplorerLayout(restored.panel)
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
    precondition(panel.convert(panel.bounds, to: nil).maxX <= rail.convert(rail.bounds, to: nil).minX)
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
    precondition(panel.mode == .pins && panel.search.isHidden && !controller.temporarilyRevealed)
    precondition(!panel.tree.isHidden && controller.editor?.selectedRange() == selection)
}

@MainActor
private func checkPinHeader(_ controller: WorkspaceWindow) {
    let panel = controller.panel
    let panes = panel.explorer
    let header = panes.pinHeader
    let selected = panel.tree.selection
    let editor = controller.editor
    precondition(!header.isHidden && !header.expanded && panes.hint.isHidden && panel.search.isHidden)
    let point = NSPoint(x: 13, y: header.frame.midY)
    precondition(panes.hitTest(panes.convert(point, to: panes.superview)) === header)
    header.performClick(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(!panes.hint.isHidden && header.expanded)
    precondition(panes.hint.frame.width >= panes.hint.intrinsicContentSize.width)
    let frame = header.frame
    header.performClick(nil)
    panes.star.performClick(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(!panel.list.isHiddenOrHasHiddenAncestor && panes.hint.isHidden && header.frame == frame)
    header.performClick(nil)
    precondition(panel.list.isHiddenOrHasHiddenAncestor && !panel.tree.isHidden)
    controller.quickMove(nil)
    precondition(header.isHiddenOrHasHiddenAncestor)
    panel.cancel()
    precondition(!header.isHiddenOrHasHiddenAncestor && panel.list.isHiddenOrHasHiddenAncestor)
    header.performClick(nil)
    controller.toggleCurrentPin(nil)
    panel.layoutSubtreeIfNeeded()
    precondition(panel.pins.isEmpty && !header.isHidden && !panes.hint.isHidden && header.frame == frame)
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
private func checkQuickMove(_ controller: WorkspaceWindow) async throws {
    let panel = controller.panel
    let search = panel.search
    controller.toggleNavigation(nil)
    precondition(controller.sidebarItem?.isCollapsed == true)
    controller.quickMove(nil)
    precondition(controller.sidebarItem?.isCollapsed == false && panel.isSearching)
    let list = panel.find.list
    precondition(list.items.isEmpty && !controller.finding.active)
    precondition(panel.list.isHiddenOrHasHiddenAncestor)
    let field = search.currentEditor() as! NSTextView
    precondition(field === search.input)
    checkAppFont(field.font, size: 13, hangul: "NanumSquareNeo-bRg")
    let here = NSRange(location: NSNotFound, length: 0)
    field.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
        precondition(!search.control(search, textView: field, doCommandBy: selector))
    }
    precondition(field.hasMarkedText() && panel.isSearching)
    precondition(list.items.isEmpty && !controller.finding.active)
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
    try await waitForFind { list.items.count == 2 && list.items.allSatisfy { $0.item.text == "결정" } }
    field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!panel.isSearching && controller.sidebarItem?.isCollapsed == true)
    precondition(controller.rail.search.state == .off && search.isHidden)
    controller.quickMove(nil)
    let input = search.currentEditor() as! NSTextView
    precondition(input.string.isEmpty)
    input.insertText("결정", replacementRange: here)
    try await waitForFind { list.items.count == 2 }
    precondition(list.items.contains { $0.item.path.hasSuffix("회의 › 회의록") })
    precondition(list.items.contains { $0.item.path.hasSuffix("후속 작업") })
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(list.selectedRow == 1 && controller.currentID == list.selected?.item.id.documentID)
    precondition(controller.window?.firstResponder === input)
    input.doCommand(by: #selector(NSResponder.moveUp(_:)))
    precondition(list.selectedRow == 0 && controller.currentID == list.selected?.item.id.documentID)
    precondition(controller.window?.firstResponder === input)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!panel.isSearching && controller.sidebarItem?.isCollapsed == true)
    precondition(controller.window?.firstResponder === controller.editor)
}
