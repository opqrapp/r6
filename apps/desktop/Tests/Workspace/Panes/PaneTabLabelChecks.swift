import AppKit

@MainActor
func checkPaneTabLabels() throws {
    try checkMixedTabPaths()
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
    let toolbar = owner.paneView.toolbar
    let star = toolbar.star
    precondition(!star.isEnabled && star.toolTip == "즐겨찾기에 추가")
    try owner.start()
    window.setContentSize(CGSize(width: 1_260, height: 760))
    window.contentView?.layoutSubtreeIfNeeded()
    // AppKit includes the button's focus ring outside its alignment rectangle.
    let button = toolbar.convert(star.alignmentRect(forFrame: star.frame), from: star.superview)
    precondition(abs(button.width - 26) <= 0.5 && abs(button.height - 26) <= 0.5, "\(button)")
    precondition(abs(button.maxX - (toolbar.bounds.maxX - 10)) <= 0.5)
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
    precondition(star.isEnabled && star.toolTip == "가격 가지를 즐겨찾기에 추가")
    precondition(star.accessibilityLabel() == star.toolTip)
    precondition(header.title.lineBreakMode == .byTruncatingTail)
    precondition(header.title.stringValue == a.name && header.toolTip?.hasSuffix(" › 가격") == true)

    // Reopening a document selects its original editor, retaining branch navigation.
    try owner.openPaneTab(a.id)
    precondition(owner.paneLayout.tabIDs == [first.id] && owner.editor === editor)
    owner.editor!.insertText("판매 ", replacementRange: NSRange(location: 0, length: 0))
    try owner.saveCurrent()
    precondition(star.toolTip == "판매 가격 가지를 즐겨찾기에 추가")
    precondition(header.title.stringValue == a.name)
    precondition(header.accessibilityLabel()?.contains(owner.path(a) + " › 판매 가격") == true)

    try owner.openPaneTab(b.id)
    let secondTab = owner.paneLayout.activeTab!.id
    let other = owner.paneView.tabs[secondTab]!
    precondition(header.title.stringValue.hasPrefix(product.name))
    precondition(header.title.lineBreakMode == .byTruncatingMiddle)
    precondition(other.title.stringValue.hasPrefix(sales.name))
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: 1)!
    let menu = header.menu(for: click)
    checkAppFont(menu?.font, size: NSFont.systemFontSize, hangul: "NanumSquareNeo-bRg")
    precondition(menu?.item(withTitle: "오른쪽으로 분할") != nil)
    precondition(owner.paneLayout.activeTab?.id == first.id)
    window.contentView?.layoutSubtreeIfNeeded()
    let singleTitle = header.title.stringValue
    let singleFrame = header.title.frame

    let firstPane = owner.paneLayout.activePane!
    try owner.openInPane(b.id, at: firstPane, direction: .right)
    let second = owner.paneLayout.activePane!
    let moved = owner.paneView.tabs[secondTab]!
    precondition(moved.superview === owner.paneView.tiles[second]?.tabBar)
    owner.performPaneAction(.zoom(firstPane))
    precondition(owner.currentID == a.id && owner.paneView.tiles[second]?.isHidden == true)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(header.title.stringValue == singleTitle && header.title.frame == singleFrame)
    precondition(header.accessibilityLabel()?.contains("패널") == false)

    // Only the failed document shows the error, even when zoom hides its pane.
    owner.saves.failures[b.id] = WorkspaceIssue("저장 실패 검사")
    owner.updateStatus()
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(header.accessibilityLabel()?.contains("저장 실패") == false)
    precondition(moved.toolTip?.contains("저장 실패") == true)
    precondition(owner.paneView.toolbar.list.toolTip?.contains("저장 실패") == true)
    precondition(star.toolTip == "판매 가격 가지를 즐겨찾기에 추가")
    precondition(header.title.stringValue == singleTitle && header.title.frame == singleFrame)
    owner.saves.failures[b.id] = nil
    owner.updateStatus()
    precondition(moved.toolTip?.contains("저장 실패") == false)
    precondition(owner.paneLayout.zoomed == firstPane)

    let layout = owner.paneLayout
    let splitMenu = header.menu(for: click)!
    guard case .split(firstPane, .right) = splitMenu.item(withTitle: "오른쪽으로 분할")?.representedObject as? PaneAction,
          case .split(firstPane, .down) = splitMenu.item(withTitle: "아래로 분할")?.representedObject as? PaneAction else {
        preconditionFailure("탭이 하나인 패널에서도 현재 문서를 양쪽에 열 수 있어야 합니다.")
    }
    let detach = splitMenu.indexOfItem(withTitle: "탭을 새 창으로 이동")
    precondition(detach >= 0 && owner.validateMenuItem(splitMenu.items[detach]))
    splitMenu.performActionForItem(at: detach)
    let child = owner.detachedWindows.first!
    precondition(child.paneLayout.activeTab == layout.activeTab && child.editor === editor)
    precondition(child.paneView.toolbar.star.toolTip == "판매 가격 가지를 즐겨찾기에 추가")
    precondition(star.toolTip == "회의록 문서를 즐겨찾기에 추가")
    let rejoin = child.paneView.tabs[first.id]!.menu(for: click)!
    rejoin.update()
    let attach = rejoin.indexOfItem(withTitle: "탭을 주 창으로 이동")
    precondition(attach >= 0)
    rejoin.performActionForItem(at: attach)
    precondition(owner.detachedWindows.isEmpty && owner.paneLayout.activeTab == layout.activeTab)
}

@MainActor
private func checkMixedTabPaths() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let first = try WorkspaceStore(url: directory.appending(component: "기획"), create: true)
    let second = try WorkspaceStore(url: directory.appending(component: "개발"), create: true)
    defer {
        clearNavigationHistory(first)
        clearNavigationHistory(second)
    }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "안건")])
    let note = try first.create(.document, name: "회의록", parent: nil, rows: [row])
    try second.localWrite { edits in edits.append(try second.insert(note, rows: nil)) }
    let other = try second.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: first)
    defer { owner.close() }
    try owner.start()
    owner.window?.setContentSize(CGSize(width: 1_200, height: 760))
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    try owner.openDocument(note.id)
    owner.toggleCurrentPin(nil)
    owner.editor?.setSelectedRange(NSRange(location: 1, length: 0))
    let left = owner.paneLayout.activePane!
    let a = owner.paneLayout.activeTab!.id
    let space = PaneWorkspace(store: second)
    try owner.openDocument(note.id, in: space, preview: true)
    let b = owner.paneLayout.activeTab!.id
    let tabs = owner.paneView.tabs
    let labels = [tabs[a], tabs[b]].compactMap { $0?.title.stringValue }
    precondition(Set(labels) == ["회의록 · 1", "회의록 · 2"])
    precondition(tabs[a]?.toolTip == "기획  ›  회의록")
    precondition(tabs[b]?.toolTip == "개발  ›  회의록 · 임시 탭")
    owner.performPaneAction(.splitTab(b, left, .right))
    let right = owner.paneLayout.activePane!
    precondition(left != right)
    let star = owner.paneView.toolbar.star
    precondition(star.toolTip == "회의록 문서를 즐겨찾기에 추가")
    star.performClick(nil)
    precondition(owner.space === space && space.navigation.pins == [.document(note.id)])
    precondition(star.toolTip == "회의록 문서를 즐겨찾기에서 제거")
    star.performClick(nil)
    precondition(space.navigation.pins.isEmpty && star.toolTip == "회의록 문서를 즐겨찾기에 추가")

    owner.activateTab(a)
    precondition(star.toolTip == "회의록 문서를 즐겨찾기에서 제거")
    precondition([owner.paneView.tabs[a], owner.paneView.tabs[b]].compactMap { $0?.title.stringValue } == labels)
    try owner.openDocument(other.id, in: space, preview: true)
    let preview = owner.paneLayout.previewTabID!
    owner.activateTab(a)
    let menu = owner.paneView.tabMenu()
    precondition(menu.items.contains { $0.title.hasSuffix("개발  ›  일정") })
    owner.performPaneAction(.closeTab(b))
    precondition(owner.store === first && owner.paneLayout.groups.count == 1)
    try owner.reopenPanes()
    precondition(owner.store === second && owner.paneLayout.activeTab?.id == b)
    precondition(owner.paneLayout.group(left)?.previewTabID == preview)

    // Each archive keeps only its own tabs, including panes mixed before shutdown.
    try owner.saveForClose()
    let planning = WorkspaceWindow(store: first)
    let development = WorkspaceWindow(store: second)
    defer {
        planning.close()
        development.close()
    }
    try planning.start()
    try development.start()
    precondition(planning.paneLayout.tabIDs == [a] && planning.paneLayout.groups.count == 1)
    precondition(planning.editor?.selectedRange() == NSRange(location: 1, length: 0))
    precondition(development.paneLayout.tabIDs == [preview, b])
    precondition(development.paneLayout.group(left)?.previewTabID == preview)
    precondition(development.paneLayout.group(right)?.active == b)
    precondition(development.paneView.tabs[b]?.title.stringValue == note.name)
    try checkMixedWindowPin(owner, first: a, second: b)
    checkMatchingWorkspaceNames(owner, first: a, second: b)
    print("다른 공간의 동명 탭 경로·즐겨찾기·닫은 탭과 공간별 분할 배치 복원 통과")
}

@MainActor
private func checkMixedWindowPin(_ owner: WorkspaceWindow, first: UUID, second: UUID) throws {
    owner.activateTab(first)
    let destination = owner.panel.pins.first!
    let next = try owner.store.create(.document, name: "요약", parent: nil)
    try owner.openDocument(next.id)
    let tab = owner.paneLayout.activeTab!.id
    let detached = owner.detachTab(tab, at: CGPoint(x: 400, y: 450))!
    defer { detached.close() }
    owner.activateTab(second)
    precondition(owner.space !== detached.space)
    try detached.openDestination(destination)
    precondition(owner.space === detached.space && owner.paneLayout.activeTab?.id == first)
    precondition(detached.paneLayout.tabIDs == [tab])
}

@MainActor
private func checkMatchingWorkspaceNames(_ owner: WorkspaceWindow, first: UUID, second: UUID) {
    let home = AccountOrganization(id: "home", name: "개인", role: "admin")
    let team = AccountOrganization(id: "team", name: "개발팀", role: "admin")
    let profile = AccountProfile(userID: "u", email: "u@example.invalid", personalOrganizationID: home.id,
                                 organizations: [home, team])
    let a = owner.panes.contents[first]!.space
    let b = owner.panes.contents[second]!.space
    a.name = "업무"
    b.name = a.name
    precondition(owner.panePath(first) != owner.panePath(second))
    a.remoteID = "a"
    b.remoteID = "b"
    let choices = [
        WorkspaceChoice(id: "a", name: a.name, organizationID: home.id, remote: nil, copy: nil, isDefault: true),
        WorkspaceChoice(id: "b", name: b.name, organizationID: team.id, remote: nil, copy: nil, isDefault: false)
    ]
    owner.sidebar.configure(profile: profile, choices: choices, currentID: "a", offline: true)
    precondition(owner.panePath(first) == "개인  ›  업무  ›  회의록")
    precondition(owner.panePath(second) == "개발팀  ›  업무  ›  회의록")
}
