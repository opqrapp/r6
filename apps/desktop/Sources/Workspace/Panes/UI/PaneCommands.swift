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
}

extension NSMenu {
    private func paneCommand(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
                             run: @escaping @MainActor (WorkspaceWindow) -> Void) {
        let item = PaneMenuItem(title: title, action: #selector(WorkspaceWindow.runPaneCommand(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.perform = run
        addItem(item)
    }

    func installPaneCommands() {
        func active(_ title: String, _ key: String = "", _ action: @escaping @MainActor (UUID) -> PaneAction) {
            paneCommand(title, key) { owner in
                if let id = owner.paneLayout.activePane { owner.performPaneAction(action(id)) }
            }
        }
        paneCommand("새 탭…", "t") { $0.performPaneAction(.newTab) }
        paneCommand("닫은 패널 다시 열기", "t", [.command, .shift]) { $0.performPaneAction(.reopen) }
        paneCommand("탭 닫기") { owner in
            if let id = owner.paneLayout.activeTab?.id { owner.performPaneAction(.closeTab(id)) }
        }
        paneCommand("이전 탭", "\t", [.control, .shift]) { $0.performPaneAction(.nextTab(false)) }
        paneCommand("다음 탭", "\t", .control) { $0.performPaneAction(.nextTab(true)) }
        paneCommand("탭 및 패널 목록…") { $0.paneView.showList() }
        for (name, shift) in [("탭을 왼쪽으로 이동", -1), ("탭을 오른쪽으로 이동", 1)] {
            paneCommand(name) { owner in
                let layout = owner.paneLayout
                guard let tab = layout.activeTab, let index = layout.tabs.firstIndex(where: { $0.id == tab.id }),
                      layout.tabs.indices.contains(index + shift) else { return }
                owner.performPaneAction(.reorder(tab.id, index + shift))
            }
        }
        addItem(.separator())
        active("오른쪽으로 분할", "d") { .split($0, .right) }
        active("아래로 분할") { .split($0, .down) }
        active("왼쪽으로 분할") { .split($0, .left) }
        active("위로 분할") { .split($0, .up) }
        active("패널 확대 또는 복귀") { .zoom($0) }
        active("패널 띄우기 또는 다시 붙이기") { .toggleFloat($0) }
        active("패널 최소화") { .minimize($0) }
        paneCommand("균등 배치") { $0.performPaneAction(.balance) }
        paneCommand("패널 이동 및 교환…") { $0.paneView.showMoveMenu() }
        addItem(.separator())
        paneCommand("방문한 패널 뒤로") { $0.performPaneAction(.back) }
        paneCommand("방문한 패널 앞으로") { $0.performPaneAction(.forward) }
        let directions: [(String, PaneDirection)] = [("왼쪽", .left), ("오른쪽", .right), ("위", .up), ("아래", .down)]
        for (label, direction) in directions {
            paneCommand("\(label) 패널에 초점") { $0.performPaneAction(.focus(direction)) }
        }
        let move = NSMenu()
        addItem(withTitle: "패널 위치 및 크기", action: nil, keyEquivalent: "").submenu = move
        for (label, direction) in directions {
            move.paneCommand("\(label)로 패널 이동") { owner in
                if !owner.paneView.moveFloating(direction) { owner.performPaneAction(.shift(direction)) }
            }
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

    @objc func showList() {
        guard let owner else { return }
        let menu = NSMenu()
        for (index, tab) in owner.paneLayout.tabs.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for id in tab.panes {
                let state = tab.minimized.contains(id) ? " · 최소화" : ""
                let title = "\(index + 1)   \(owner.paneTitle(id))\(state)"
                add(menu, title, .activate(id), selected: id == owner.paneLayout.activePane)
            }
        }
        menu.popUp(positioning: nil, at: CGPoint(x: bounds.maxX - 30, y: paneBounds.minY), in: self)
    }

    func showMoveMenu() {
        guard let id = owner?.paneLayout.activePane else { return }
        let point = tiles[id]?.frame.origin ?? paneBounds.origin
        moveMenu(id).popUp(positioning: nil, at: point, in: self)
    }

    func moveMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        guard let owner, let tab = owner.paneLayout.activeTab else { return menu }
        add(menu, "새 탭으로 이동", .send(id, nil))
        for (index, target) in owner.paneLayout.tabs.enumerated() where target.id != tab.id {
            add(menu, "\(index + 1)번 탭으로 이동 · \(owner.paneTitle(target.active))", .send(id, target.id))
        }
        for (index, target) in tab.panes.enumerated() where target != id && !tab.minimized.contains(target) {
            let title = "\(index + 1)번 패널 · \(owner.paneTitle(target))"
            let sub = NSMenu()
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
            add(sub, "위치 교환", .move(id, target, nil))
            add(sub, "왼쪽에 놓기", .move(id, target, .left))
            add(sub, "오른쪽에 놓기", .move(id, target, .right))
            add(sub, "위에 놓기", .move(id, target, .up))
            add(sub, "아래에 놓기", .move(id, target, .down))
        }
        menu.addItem(.separator())
        add(menu, "오른쪽으로 분할", .split(id, .right))
        add(menu, "아래로 분할", .split(id, .down))
        add(menu, tab.zoomed == id ? "확대 해제" : "확대", .zoom(id))
        add(menu, tab.floating[id] != nil ? "다시 붙이기" : "띄우기", .toggleFloat(id))
        add(menu, "최소화", .minimize(id))
        add(menu, "닫기", .close(id))
        return menu
    }
}
