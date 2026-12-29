import AppKit

enum SidebarFileCommand {
    case cut, copy, paste, cancel
}

extension SidebarTree {
    @objc func cut(_ sender: Any?) { fileCommand(.cut) }
    @objc func copy(_ sender: Any?) { fileCommand(.copy) }
    @objc func paste(_ sender: Any?) { fileCommand(.paste) }

    // A hidden document shortcut and an empty selection must never mean the workspace root.
    @discardableResult
    func fileCommand(_ command: SidebarFileCommand, execute: Bool = true) -> Bool {
        guard window?.firstResponder === self, !isHiddenOrHasHiddenAncestor,
              let sidebar, let onFileCommand = sidebar.onFileCommand else { return false }
        let entry: WorkspaceEntry?
        if command == .cancel {
            entry = nil
        } else {
            guard sidebar.canOrganize, sidebar.activeSpaceVisible, numberOfSelectedRows == 1 else { return false }
            let node = node(at: selectedRow)
            if let item = node as? SidebarItem, item.space === sidebar.active,
               sidebar.nameEdit?.displays(item) != true {
                entry = item.entry
            } else if command == .paste, (node as? SidebarSpace) === sidebar.active {
                entry = nil
            } else {
                return false
            }
        }
        guard sidebar.canFileCommand?(command, entry) == true else { return false }
        if execute { onFileCommand(command, entry) }
        return true
    }
}

extension WorkspaceSidebar {
    private struct FileMenuCommand {
        let command: SidebarFileCommand
        let space: SidebarSpace
        let entry: WorkspaceEntry?
    }

    func addFileCommands(to menu: NSMenu, entry: WorkspaceEntry?) {
        guard onFileCommand != nil else { return }
        func add(_ command: SidebarFileCommand, _ title: String, _ symbol: String, _ key: String) {
            let option = menu.addItem(withTitle: title, action: #selector(invokeFileCommand(_:)), keyEquivalent: key)
            option.target = self
            option.representedObject = FileMenuCommand(command: command, space: active, entry: entry)
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = canFileCommand?(command, entry) == true
        }
        menu.addItem(.separator())
        if entry != nil { add(.cut, "오려두기", "scissors", "x") }
        if let entry, entry.kind != .folder {
            add(.copy, "복사하기", "doc.on.doc", "c")
            let title = entry.kind == .document ? "이 문서가 있는 폴더에 붙여넣기" : "이 파일이 있는 폴더에 붙여넣기"
            add(.paste, title, "doc.on.clipboard", "v")
        } else {
            add(.paste, "여기에 붙여넣기", "doc.on.clipboard", "v")
        }
    }

    @objc private func invokeFileCommand(_ sender: NSMenuItem) {
        // The clicked row can change while its menu is open. Never fall back to the selection.
        guard let request = sender.representedObject as? FileMenuCommand,
              request.space === active, activeSpaceVisible, canOrganize else { return }
        if let entry = request.entry {
            guard let item = active.items[entry.id], entry.matchesExplorerItem(item.entry),
                  nameEdit?.displays(item) != true else { return }
        }
        guard canFileCommand?(request.command, request.entry) == true else { return }
        onFileCommand?(request.command, request.entry)
    }
}
