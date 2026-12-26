import AppKit

extension WorkspaceSidebar {
    func contextMenu(row: Int) -> NSMenu {
        let node = node(at: row)
        if let root = node as? SidebarSpace { return spaceMenu(root) }
        let item = node as? SidebarItem
        if let item, item.space !== active { return previewMenu(item) }
        guard activeSpaceVisible, !(node is SidebarNotice) else { return NSMenu() }
        return menu(for: item?.entry, canAttach: canAttach)
    }

    func addMenu() -> NSMenu {
        if let choice = selectedSpace { return onWorkspaceMenu?(choice) ?? NSMenu() }
        guard activeSpaceVisible else { return NSMenu() }
        let entry = selection
        let folder = entry?.kind == .folder ? entry : entry?.parent.flatMap { active.items[$0]?.entry }
        return menu(for: entry, addLocation: folder?.name ?? "\(name) (최상위)")
    }

    @objc func showAddMenu(_ sender: NSButton) {
        addMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    func previewMenu(_ item: SidebarItem) -> NSMenu {
        let menu = NSMenu()
        guard item.entry.kind != .folder else { return menu }
        let open = menu.addItem(withTitle: "열기", action: #selector(openPreview(_:)), keyEquivalent: "")
        open.representedObject = item
        open.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)
        open.target = self
        return menu
    }

    @objc private func openPreview(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarItem, let choice = item.space?.choice,
              item.space !== active, tree.row(forItem: item) >= 0 else { return }
        onOpenSpace?(choice, item.entry)
    }

    func spaceMenu(_ space: SidebarSpace) -> NSMenu {
        let menu = space.choice.flatMap { onWorkspaceMenu?($0) } ?? NSMenu()
        guard space === active, canOrganize else { return menu }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let add = self.menu(for: nil)
        for item in add.items {
            add.removeItem(item)
            menu.addItem(item)
        }
        return menu
    }

    private struct Command {
        let spaceID: String?
        let action: WorkspaceAction
        let entry: WorkspaceEntry?
    }

    func menu(for entry: WorkspaceEntry?, addLocation: String? = nil, canAttach: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: WorkspaceAction, enabled: Bool = true) {
            let option = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = Command(spaceID: activeSpaceID, action: action, entry: entry)
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = enabled && (action == .open || canOrganize)
        }
        if let addLocation {
            menu.addItem(.sectionHeader(title: "추가 위치 · \(addLocation)"))
        } else if let entry {
            if entry.kind != .folder { add("열기", "arrow.up.forward.square", .open) }
            if entry.kind == .document {
                let pinned = isPinned?(entry.id) == true
                let title = pinned ? "바로가기에서 해제" : "바로가기에 추가"
                let pin = menu.addItem(withTitle: title, action: #selector(togglePin(_:)), keyEquivalent: "")
                pin.image = NSImage(systemSymbolName: pinned ? "star.slash" : "star", accessibilityDescription: nil)
                pin.target = self
                pin.representedObject = entry
                pin.isEnabled = onTogglePin != nil
            }
            if entry.kind == .file {
                add("파일 교체…", "arrow.triangle.2.circlepath", .replaceFile)
                menu.addItem(.separator())
                add("현재 문서에 첨부", "paperclip", .attach, enabled: canAttach)
                add("최신 파일 링크 삽입", "link", .link, enabled: canAttach)
            }
            if entry.kind != .folder { menu.addItem(.separator()) }
            add("이름 변경…", "pencil", .rename)
            add("이동…", "folder", .move)
            menu.addItem(.separator())
        }
        add("새 문서…", "square.and.pencil", .newDocument)
        add("새 폴더…", "folder.badge.plus", .newFolder)
        add("파일 추가…", "plus.rectangle.on.folder", .addFile)
        add("문서 가져오기…", "square.and.arrow.down", .importOutline)
        return menu
    }

    @objc private func togglePin(_ item: NSMenuItem) {
        guard let entry = item.representedObject as? WorkspaceEntry else { return }
        onTogglePin?(entry)
    }

    @objc private func invoke(_ item: NSMenuItem) {
        guard let command = item.representedObject as? Command, command.spaceID == activeSpaceID else { return }
        onAction?(command.action, command.entry)
    }
}
