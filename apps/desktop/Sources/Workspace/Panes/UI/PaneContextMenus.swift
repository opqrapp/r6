import AppKit

extension WorkspacePaneView {
    @objc func runMenuAction(_ item: NSMenuItem) {
        if let action = item.representedObject as? PaneAction { owner?.performPaneAction(action) }
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: PaneAction, selected: Bool = false) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: #selector(runMenuAction(_:)), keyEquivalent: "")
        item.representedObject = action
        item.target = self
        item.state = selected ? .on : .off
        return item
    }

    private func addSplits(_ menu: NSMenu, for pane: UUID, showsShortcut: Bool = false) {
        for split in PaneSplitCommand.menuOrder {
            let item = add(menu, split.command.title, split.action(for: pane))
            split.command.current.apply(to: item, showsShortcut: showsShortcut)
        }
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
                if content.visibility == .draft { menu.items.last?.image = PrivateTabIcon.image }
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
        if owner.panes.contents[group.active]?.visibility == .draft {
            title.image = PrivateTabIcon.image
            command(owner.activeEntry == nil ? "저장…" : "저장", symbol: "square.and.arrow.down",
                    action: #selector(owner.saveWorkspace(_:)))
        }
        if owner.current?.isPrivateTab != true || owner.activeEntry != nil {
            let pinned = owner.currentTarget.map(owner.navigation.pins.contains) == true
            command(pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가",
                    symbol: pinned ? "star.fill" : "star", action: #selector(owner.toggleCurrentPin(_:)))
        }
        command("파일 첨부…", symbol: "paperclip", action: #selector(owner.attachFile(_:)))
        menu.addItem(.separator())
        addSplits(menu, for: id, showsShortcut: true)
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
        addSplits(menu, for: group.id)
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
        addSplits(menu, for: id)
        if owner.paneLayout.groups.count > 1 {
            add(menu, owner.paneLayout.zoomed == id ? "확대 해제" : "확대", .zoom(id))
        }
        add(menu, owner.tabCloseHelp(group.active), .closeTab(group.active))
        return menu
    }
}
