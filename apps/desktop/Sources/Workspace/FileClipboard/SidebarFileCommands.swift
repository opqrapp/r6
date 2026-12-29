import AppKit

enum SidebarFileCommand {
    case cut, copy, paste, cancel
}

struct SidebarFileRequest {
    let command: SidebarFileCommand
    let space: SidebarSpace
    let entries: [WorkspaceEntry]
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
        if command == .cancel {
            return onFileCommand(.init(command: command, space: sidebar.active, entries: []), execute)
        }
        guard selectedRow >= 0, command != .paste || numberOfSelectedRows == 1 else { return false }
        let node = node(at: selectedRow)
        let item = node as? SidebarItem
        guard let space = item?.space ?? (node as? SidebarSpace) else { return false }
        let request = sidebar.fileRequest(command, in: space, entry: item?.entry)
        return onFileCommand(request, execute)
    }
}

extension WorkspaceSidebar {
    // Right-clicking outside the selection acts on that row only. Never drop part of a selection.
    func fileRequest(_ command: SidebarFileCommand, in space: SidebarSpace, entry: WorkspaceEntry?) -> SidebarFileRequest {
        var entries = entry.map { [$0] } ?? []
        if command == .cut || command == .copy, let entry, let node = space.items[entry.id],
           tree.numberOfSelectedRows > 1, tree.isRowSelected(tree.row(forItem: node)) {
            entries = tree.selectedRowIndexes.compactMap { row in
                guard let item = self.node(at: row) as? SidebarItem, item.space === space else { return nil }
                return item.entry
            }
            if entries.count != tree.numberOfSelectedRows { entries = [] }
        }
        return SidebarFileRequest(command: command, space: space, entries: entries)
    }

    func addFileCommands(to menu: NSMenu, in space: SidebarSpace, entry: WorkspaceEntry?) {
        guard let onFileCommand else { return }
        func add(_ command: SidebarFileCommand, _ title: String, _ symbol: String, _ key: String) {
            let request = fileRequest(command, in: space, entry: entry)
            let option = menu.addItem(withTitle: title, action: #selector(invokeFileCommand(_:)), keyEquivalent: key)
            option.target = self
            option.representedObject = request
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = onFileCommand(request, false)
        }
        menu.addItem(.separator())
        if entry != nil {
            add(.cut, "오려두기", "scissors", "x")
            if entry?.kind != .folder || spaces.values.contains(where: { canTransfer(from: space, to: $0) }) {
                add(.copy, "복사하기", "doc.on.doc", "c")
            }
        }
        if let entry, entry.kind != .folder {
            let title = entry.kind == .document ? "이 문서가 있는 폴더에 붙여넣기" : "이 파일이 있는 폴더에 붙여넣기"
            add(.paste, title, "doc.on.clipboard", "v")
        } else {
            add(.paste, "여기에 붙여넣기", "doc.on.clipboard", "v")
        }
    }

    @objc private func invokeFileCommand(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? SidebarFileRequest else { return }
        _ = onFileCommand?(request, true)
    }
}
