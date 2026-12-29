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

final class PaneMenuItem: CommandMenuItem {
    var available: @MainActor (WorkspaceWindow) -> Bool = { _ in false }
    var perform: (@MainActor (WorkspaceWindow) -> Void)?

    @MainActor
    func isAvailable(in owner: WorkspaceWindow) -> Bool {
        !owner.importing && !owner.panes.switching && owner.window?.attachedSheet == nil && available(owner)
    }
}

extension PaneSplitCommand {
    func action(for pane: UUID) -> PaneAction { .split(pane, direction) }
}

extension WorkspaceWindow {
    @objc fileprivate func runPaneCommand(_ sender: NSMenuItem) {
        guard let item = sender as? PaneMenuItem, item.isAvailable(in: self) else { return }
        item.perform?(self)
    }

    fileprivate func canVisit(back: Bool) -> Bool {
        var history = paneHistory
        return history.step(back: back, in: paneLayout) != nil
    }

    fileprivate func hasNeighbor(_ direction: PaneDirection) -> Bool {
        guard let pane = paneLayout.activePane else { return false }
        return paneLayout.neighbor(of: pane, toward: direction, in: paneView.paneBounds) != nil
    }

    fileprivate func moveTab(by shift: Int) -> PaneAction? {
        guard let group = paneLayout.activeGroup,
              let index = group.tabs.firstIndex(where: { $0.id == group.active }),
              group.tabs.indices.contains(index + shift) else { return nil }
        return .reorder(group.active, index + shift)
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
    @MainActor
    private func paneCommand(_ command: DesktopCommand, when available: @escaping @MainActor (WorkspaceWindow) -> Bool,
                             run: @escaping @MainActor (WorkspaceWindow) -> Void) {
        let item = PaneMenuItem(title: command.title, action: #selector(WorkspaceWindow.runPaneCommand(_:)), keyEquivalent: "")
        command.apply(to: item)
        item.available = available
        item.perform = run
        addItem(item)
    }

    @MainActor
    func addTabWindowCommand(for owner: WorkspaceWindow? = nil) {
        let command = DesktopCommand(id: "pane.moveTabBetweenWindows", title: "탭을 새 창으로 이동")
        let item = command.menuItem(action: #selector(WorkspaceWindow.moveTabBetweenWindows(_:)))
        addItem(item)
        item.target = owner
    }

    @MainActor
    func installPaneCommands() {
        let hasPane: @MainActor (WorkspaceWindow) -> Bool = { $0.paneLayout.activePane != nil }
        let multiple: @MainActor (WorkspaceWindow) -> Bool = { $0.paneLayout.groups.count > 1 }
        let tabs: @MainActor (WorkspaceWindow) -> Bool = { ($0.paneLayout.activeGroup?.tabs.count ?? 0) > 1 }

        paneCommand(PaneTabCommands.newTab, when: { _ in true }) { $0.performPaneAction(.newTab) }
        addTabWindowCommand()
        paneCommand(PaneTabCommands.reopenTab, when: { !$0.closedPanes.isEmpty }) { $0.performPaneAction(.reopen) }
        paneCommand(.init(id: "pane.closeTab", title: "탭 닫기"), when: hasPane) { owner in
            if let id = owner.paneLayout.activeTab?.id { owner.performPaneAction(.closeTab(id)) }
        }
        paneCommand(PaneTabCommands.previousTab, when: tabs) { $0.performPaneAction(.nextTab(false)) }
        paneCommand(PaneTabCommands.nextTab, when: tabs) { $0.performPaneAction(.nextTab(true)) }
        paneCommand(.init(id: "pane.showList", title: "탭 및 패널 목록…"), when: hasPane) { $0.paneView.showList() }
        for (name, shift) in [("탭을 왼쪽으로 이동", -1), ("탭을 오른쪽으로 이동", 1)] {
            let id = shift < 0 ? "pane.moveTabLeft" : "pane.moveTabRight"
            paneCommand(.init(id: id, title: name), when: { $0.moveTab(by: shift) != nil }) { owner in
                if let action = owner.moveTab(by: shift) { owner.performPaneAction(action) }
            }
        }
        addItem(.separator())
        // The split operation itself explains insufficient space or a full tab bar.
        for split in PaneSplitCommand.all {
            paneCommand(split.command, when: hasPane) { owner in
                if let pane = owner.paneLayout.activePane { owner.performPaneAction(split.action(for: pane)) }
            }
        }
        paneCommand(.init(id: "pane.zoom", title: "패널 확대 또는 복귀"), when: multiple) { owner in
            if let pane = owner.paneLayout.activePane { owner.performPaneAction(.zoom(pane)) }
        }
        paneCommand(.init(id: "pane.balance", title: "균등 배치"), when: multiple) { $0.performPaneAction(.balance) }
        paneCommand(.init(id: "pane.showMoveMenu", title: "패널 이동 및 교환…"), when: multiple) {
            $0.paneView.showMoveMenu()
        }
        addItem(.separator())
        paneCommand(.init(id: "pane.back", title: "방문한 탭 뒤로"), when: { $0.canVisit(back: true) }) {
            $0.performPaneAction(.back)
        }
        paneCommand(.init(id: "pane.forward", title: "방문한 탭 앞으로"), when: { $0.canVisit(back: false) }) {
            $0.performPaneAction(.forward)
        }
        addDirectionalCommands()
    }

    @MainActor
    private func addDirectionalCommands() {
        let directions: [(String, PaneDirection)] = [("왼쪽", .left), ("오른쪽", .right), ("위", .up), ("아래", .down)]
        for (label, direction) in directions {
            let command = DesktopCommand(id: "pane.focus.\(direction.rawValue)", title: "\(label) 패널에 초점")
            paneCommand(command, when: { $0.hasNeighbor(direction) }) { $0.performPaneAction(.focus(direction)) }
        }
        let move = NSMenu.r6Menu(title: "패널 위치 및 크기")
        addItem(withTitle: move.title, action: nil, keyEquivalent: "").submenu = move
        for (label, direction) in directions {
            let command = DesktopCommand(id: "pane.shift.\(direction.rawValue)", title: "\(label)로 패널 이동")
            move.paneCommand(command, when: { $0.hasNeighbor(direction) }) { $0.performPaneAction(.shift(direction)) }
        }
        move.addItem(.separator())
        for (label, direction) in directions {
            let command = DesktopCommand(id: "pane.resize.\(direction.rawValue)", title: "\(label)로 크기 조절")
            move.paneCommand(command, when: { $0.paneView.divider(for: direction) != nil }) {
                $0.paneView.adjustSize(direction)
            }
        }
    }
}
