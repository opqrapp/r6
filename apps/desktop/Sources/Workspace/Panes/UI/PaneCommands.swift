import AppKit

extension NSWindow {
    @objc func closePaneOrWindow(_ sender: Any?) {
        guard let owner = windowController as? WorkspaceWindow, let active = owner.paneLayout.activePane else {
            performClose(sender)
            return
        }
        owner.performPaneAction(.close(active))
    }
}

private final class PaneMenuItem: NSMenuItem {
    var perform: (@MainActor (WorkspaceWindow) -> Void)?
}

extension WorkspaceWindow {
    @objc fileprivate func runPaneCommand(_ sender: NSMenuItem) {
        (sender as? PaneMenuItem)?.perform?(self)
    }

    @objc func moveTabBetweenWindows(_ sender: NSMenuItem) {
        guard let tab = paneLayout.activeTab, let frame = window?.frame else { return }
        if movesWindowOnTabDrag, let primary = panes.primary {
            transferTab(tab.id, to: primary, at: primary.paneLayout.activeGroup?.tabs.count ?? 0)
        } else {
            detachTab(tab.id, at: CGPoint(x: frame.midX, y: frame.maxY - 72))
        }
    }
}

extension NSMenu {
    private func paneCommand(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
                             run: @escaping @MainActor (WorkspaceWindow) -> Void) {
        let item = PaneMenuItem(title: title, action: #selector(WorkspaceWindow.runPaneCommand(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.perform = run
        addItem(item)
    }

    func addTabWindowCommand(for owner: WorkspaceWindow? = nil) {
        let item = addItem(withTitle: "탭을 새 창으로 이동",
                           action: #selector(WorkspaceWindow.moveTabBetweenWindows(_:)), keyEquivalent: "")
        item.target = owner
    }

    func installPaneCommands() {
        func active(_ title: String, _ key: String = "", _ action: @escaping @MainActor (UUID) -> PaneAction) {
            paneCommand(title, key) { owner in
                if let id = owner.paneLayout.activePane { owner.performPaneAction(action(id)) }
            }
        }
        paneCommand("새 탭…", "t") { $0.performPaneAction(.newTab) }
        addTabWindowCommand()
        paneCommand("닫은 탭 다시 열기", "t", [.command, .shift]) { $0.performPaneAction(.reopen) }
        paneCommand("탭 닫기") { owner in
            if let id = owner.paneLayout.activeTab?.id { owner.performPaneAction(.closeTab(id)) }
        }
        paneCommand("이전 탭", "\t", [.control, .shift]) { $0.performPaneAction(.nextTab(false)) }
        paneCommand("다음 탭", "\t", .control) { $0.performPaneAction(.nextTab(true)) }
        paneCommand("탭 및 패널 목록…") { $0.paneView.showList() }
        for (name, shift) in [("탭을 왼쪽으로 이동", -1), ("탭을 오른쪽으로 이동", 1)] {
            paneCommand(name) { owner in
                let layout = owner.paneLayout
                guard let group = layout.activeGroup,
                      let index = group.tabs.firstIndex(where: { $0.id == group.active }),
                      group.tabs.indices.contains(index + shift) else { return }
                owner.performPaneAction(.reorder(group.active, index + shift))
            }
        }
        addItem(.separator())
        active("오른쪽으로 분할", "d") { .split($0, .right) }
        active("아래로 분할") { .split($0, .down) }
        active("왼쪽으로 분할") { .split($0, .left) }
        active("위로 분할") { .split($0, .up) }
        active("패널 확대 또는 복귀") { .zoom($0) }
        paneCommand("균등 배치") { $0.performPaneAction(.balance) }
        paneCommand("패널 이동 및 교환…") { $0.paneView.showMoveMenu() }
        addItem(.separator())
        paneCommand("방문한 탭 뒤로") { $0.performPaneAction(.back) }
        paneCommand("방문한 탭 앞으로") { $0.performPaneAction(.forward) }
        let directions: [(String, PaneDirection)] = [("왼쪽", .left), ("오른쪽", .right), ("위", .up), ("아래", .down)]
        for (label, direction) in directions {
            paneCommand("\(label) 패널에 초점") { $0.performPaneAction(.focus(direction)) }
        }
        let move = NSMenu.r6Menu()
        addItem(withTitle: "패널 위치 및 크기", action: nil, keyEquivalent: "").submenu = move
        for (label, direction) in directions {
            move.paneCommand("\(label)로 패널 이동") { $0.performPaneAction(.shift(direction)) }
        }
        move.addItem(.separator())
        for (label, direction) in directions {
            move.paneCommand("\(label)로 크기 조절") { $0.paneView.adjustSize(direction) }
        }
    }
}

extension WorkspacePaneView {
    @objc func runMenuAction(_ item: NSMenuItem) {
        if let action = item.representedObject as? PaneAction { owner?.performPaneAction(action) }
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: PaneAction, selected: Bool = false) {
        let item = menu.addItem(withTitle: title, action: #selector(runMenuAction(_:)), keyEquivalent: "")
        item.representedObject = action
        item.target = self
        item.state = selected ? .on : .off
    }

    func tabMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        guard let owner else { return menu }
        for (index, group) in owner.paneLayout.groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for tab in group.tabs {
                let id = tab.id
                guard let content = owner.panes.contents[id] else { continue }
                let session = content.session
                var title = "\(index + 1)   "
                if content.space.saves.failures[session.id] != nil { title += "저장 실패 · " }
                else if session.dirty { title += "저장 대기 · " }
                title += owner.panePath(id)
                add(menu, title, .selectTab(id), selected: id == group.active)
                if session.isPrivateTab { menu.items.last?.image = PrivateTabIcon.image }
            }
        }
        return menu
    }

    @objc func showList() {
        tabMenu().popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: toolbar.list)
    }

    func moreMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        guard let owner, let group = owner.paneLayout.activeGroup else { return menu }
        let id = group.id
        func command(_ title: String, symbol: String, action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = owner
        }
        let title = menu.addItem(withTitle: owner.panePath(group.active), action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if owner.current?.isPrivateTab == true {
            title.image = PrivateTabIcon.image
            command("저장…", symbol: "square.and.arrow.down", action: #selector(owner.saveWorkspace(_:)))
        } else {
            let pinned = owner.currentTarget.map(owner.navigation.pins.contains) == true
            command(pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가",
                    symbol: pinned ? "star.fill" : "star", action: #selector(owner.toggleCurrentPin(_:)))
        }
        command("파일 첨부…", symbol: "paperclip", action: #selector(owner.attachFile(_:)))
        menu.addItem(.separator())
        add(menu, "오른쪽으로 분할", .split(id, .right))
        menu.items.last?.keyEquivalent = "d"
        add(menu, "아래로 분할", .split(id, .down))
        addDestinations(menu, for: group, in: owner)
        return menu
    }

    private func addDestinations(_ menu: NSMenu, for group: PaneGroup, in owner: WorkspaceWindow) {
        guard owner.paneLayout.groups.count > 1 else { return }
        let targets = NSMenu.r6Menu()
        for (index, target) in owner.paneLayout.groups.enumerated() where target.id != group.id {
            let title = "\(index + 1)번 패널 · \(owner.paneTitle(target.active))"
            add(targets, title, .moveTab(group.active, target.id, nil))
        }
        menu.addItem(withTitle: "탭을 다른 패널로 이동", action: nil, keyEquivalent: "").submenu = targets
    }

    func tabMenu(for group: PaneGroup) -> NSMenu {
        let menu = NSMenu.r6Menu()
        guard let owner else { return menu }
        add(menu, owner.tabCloseHelp(group.active), .closeTab(group.active))
        add(menu, "오른쪽으로 분할", .split(group.id, .right))
        add(menu, "아래로 분할", .split(group.id, .down))
        addDestinations(menu, for: group, in: owner)
        return menu
    }

    func showMoveMenu() {
        guard let id = owner?.paneLayout.activePane else { return }
        let point = tiles[id]?.frame.origin ?? paneBounds.origin
        moveMenu(id).popUp(positioning: nil, at: point, in: self)
    }

    func moveMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu.r6Menu()
        guard let owner, let group = owner.paneLayout.group(id) else { return menu }
        for (index, other) in owner.paneLayout.groups.enumerated() where other.id != id {
            let target = other.id
            let title = "\(index + 1)번 패널 · \(owner.paneTitle(other.active))"
            let sub = NSMenu.r6Menu()
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
            add(sub, "위치 교환", .move(id, target, nil))
            add(sub, "왼쪽에 놓기", .move(id, target, .left))
            add(sub, "오른쪽에 놓기", .move(id, target, .right))
            add(sub, "위에 놓기", .move(id, target, .up))
            add(sub, "아래에 놓기", .move(id, target, .down))
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        add(menu, "오른쪽으로 분할", .split(id, .right))
        add(menu, "아래로 분할", .split(id, .down))
        if owner.paneLayout.groups.count > 1 {
            add(menu, owner.paneLayout.zoomed == id ? "확대 해제" : "확대", .zoom(id))
        }
        add(menu, owner.tabCloseHelp(group.active), .closeTab(group.active))
        return menu
    }
}
