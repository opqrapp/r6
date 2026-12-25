import AppKit

extension WorkspaceSidebar {
    private struct Command {
        let action: WorkspaceAction
        let entry: WorkspaceEntry?
    }

    func menu(for entry: WorkspaceEntry?, addLocation: String? = nil, canAttach: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: WorkspaceAction, enabled: Bool = true) {
            let option = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = Command(action: action, entry: entry)
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = enabled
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
        guard let command = item.representedObject as? Command else { return }
        onAction?(command.action, command.entry)
    }
}
