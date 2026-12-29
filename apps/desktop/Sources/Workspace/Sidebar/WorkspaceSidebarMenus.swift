import AppKit

extension WorkspaceSidebar {
    func hasMenu(_ node: Any) -> Bool {
        if let organization = node as? SidebarOrganization { return organization.canManage && onOrganizationMenu != nil }
        if let space = node as? SidebarSpace { return canOrganize(space) || onWorkspaceMenu != nil }
        guard let item = node as? SidebarItem, let space = item.space else { return false }
        return item.entry.kind != .folder || canOrganize(space)
    }

    func contextMenu(row: Int) -> NSMenu {
        let node = node(at: row)
        if let node, nameEdit?.displays(node) == true { return NSMenu.r6Menu() }
        if let organization = node as? SidebarOrganization {
            return onOrganizationMenu?(organization.id) ?? NSMenu.r6Menu()
        }
        if let space = node as? SidebarSpace { return spaceMenu(space) }
        if let item = node as? SidebarItem, let space = item.space {
            return menu(in: space, item: item)
        }
        // Only the standalone tree has an unambiguous destination for blank-area clicks.
        if node == nil, activeSpaceID == nil { return menu(in: active) }
        return NSMenu.r6Menu()
    }

    func spaceMenu(_ space: SidebarSpace) -> NSMenu {
        let menu = menu(in: space)
        if let choice = space.choice, let management = onWorkspaceMenu?(choice), !management.items.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for item in management.items {
                management.removeItem(item)
                menu.addItem(item)
            }
        }
        return menu
    }

    private struct Command {
        let space: SidebarSpace
        let item: SidebarItem?
        let action: WorkspaceAction
        let activeID: String?
    }

    func canOrganize(_ space: SidebarSpace) -> Bool {
        if space === active { return canOrganize && activeSpaceVisible }
        guard let choice = space.choice, spaces[choice.id] === space,
              choice.copy?.remoteID != nil || choice.remote?.published == true else {
            return false
        }
        return (choice.remote?.access ?? choice.copy?.access)?.canOrganize ?? true
    }

    private func menu(in space: SidebarSpace, item: SidebarItem? = nil) -> NSMenu {
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: WorkspaceAction, enabled: Bool = true) {
            let option = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = Command(space: space, item: item, action: action, activeID: activeSpaceID)
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = enabled
        }
        let entry = item?.entry
        if let entry, entry.kind != .folder {
            add("열기", "arrow.up.forward.square", .open)
            if entry.kind == .document {
                let pinned = space === active ? isPinned?(entry.id) == true
                    : WorkspaceNavigation.isPinned(entry.id, in: space.choice?.copy)
                add(pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가", pinned ? "star.slash" : "star", .togglePin)
            }
        }
        guard canOrganize(space) else { return menu }
        if entry == nil || entry?.kind == .folder {
            add("새 문서…", "square.and.pencil", .newDocument)
            add("새 폴더…", "folder.badge.plus", .newFolder)
            add("파일 추가…", "plus.rectangle.on.folder", .addFile)
            add("문서 가져오기…", "square.and.arrow.down", .importOutline)
        } else if entry?.kind == .file {
            add("파일 교체…", "arrow.triangle.2.circlepath", .replaceFile)
            if space === active {
                menu.addItem(.separator())
                add("현재 문서에 첨부", "paperclip", .attach, enabled: canAttach)
                add("최신 파일 링크 삽입", "link", .link, enabled: canAttach)
            }
        }
        addFileCommands(to: menu, in: space, entry: entry)
        if entry != nil {
            menu.addItem(.separator())
            add("이름 변경…", "pencil", .rename)
            add("이동…", "folder", .move)
            if entry?.kind == .folder && entry?.isDraft == true {
                add("폴더 삭제…", "trash", .deleteDraftFolder)
            }
        }
        return menu
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? Command, command.activeID == activeSpaceID else { return }
        let space = command.space
        if let item = command.item, space.items[item.entry.id] !== item { return }
        let action = command.action
        guard action == .open || action == .togglePin || canOrganize(space) else { return }
        if space === active {
            onAction?(action, command.item?.entry)
        } else if let choice = space.choice, tree.row(forItem: space) >= 0 {
            onSpaceAction?(choice, action, command.item?.entry, false)
        }
    }
}
