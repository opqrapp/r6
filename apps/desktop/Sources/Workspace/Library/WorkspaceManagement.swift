import AppKit

enum WorkspaceExplorerAction {
    case create(String, String)
    case rename(AccountWorkspace, String)
    case moveToTrash(AccountWorkspace)
    case restore(AccountWorkspace)
    case open(WorkspaceChoice)
    case refresh
    case organization(String)
    case manage(OrganizationChange)
}

private final class WorkspaceNameCell: NSTextFieldCell {
    private let input = QuickMoveEditor(frame: .zero)

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        input.isFieldEditor = true
        return input
    }
}

extension NSAlert {
    func workspaceInput(_ placeholder: String, value: String = "") -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 286, height: 26))
        field.cell = WorkspaceNameCell(textCell: "")
        field.isEditable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = .r6Font(ofSize: 14)
        field.stringValue = value
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        accessoryView = field
        window.initialFirstResponder = field
        return field
    }
}

extension NavigationSidebar {
    func configureExplorer(library: WorkspaceLibrary, currentID: String) {
        explorerLibrary = library
        updateShares(library.choices)
        let groups = library.profile.organizations
        activeOrganizationID = library.available.first { $0.id == currentID }?.organizationID
            ?? library.copies.first { $0.remoteID == currentID }?.organizationID
        if !groups.contains(where: { $0.id == organizationID }) {
            organizationID = activeOrganizationID ?? groups.first?.id
        }
        refresh.toolTip = library.offline ? "오프라인 · 다시 연결" : "워크스페이스 새로 고침"
        refresh.setAccessibilityLabel(refresh.toolTip)
        organizations.configure()
        render()
    }

    func organizationMenu(for id: String) -> NSMenu {
        let menu = NSMenu.r6Menu()
        guard let library = explorerLibrary, library.profile.managedOrganization(id) != nil else { return menu }
        menu.autoenablesItems = false
        addExplorerItem(menu, "새 워크스페이스…", "rectangle.stack.badge.plus",
                        #selector(newWorkspace(_:)), id, enabled: !library.offline)
        addExplorerItem(menu, "휴지통…", "trash", #selector(showTrash(_:)), id, enabled: !library.offline)
        if library.offline { menu.addItem(.sectionHeader(title: "오프라인 · 이 Mac에 저장된 공간만 표시")) }
        return menu
    }

    func workspaceMenu(for choice: WorkspaceChoice) -> NSMenu {
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        let online = explorerLibrary?.offline == false
        let canOpen = choice.copy?.remoteID != nil ||
            (online && (choice.copy != nil || choice.remote?.published == true))
        let canManage = online && choice.remote?.canManage == true && choice.remote?.revision != nil &&
            explorerLibrary?.profile.managedOrganization(choice.organizationID) != nil
        let pending = choice.copy != nil && choice.copy?.remoteID == nil
        addExplorerItem(menu, pending ? "등록 다시 시도" : "워크스페이스 열기", "arrow.up.forward.square",
                        #selector(openWorkspace(_:)), choice, enabled: canOpen)
        addExplorerItem(menu, "이름 변경…", "pencil", #selector(renameWorkspace(_:)), choice, enabled: canManage)
        let remove = addExplorerItem(menu, "휴지통으로 이동…", "trash", #selector(confirmTrash(_:)),
                                     choice, enabled: canManage && !choice.isDefault)
        if choice.isDefault { remove.toolTip = "기본 워크스페이스는 휴지통으로 옮길 수 없습니다." }
        return menu
    }

    @discardableResult
    private func addExplorerItem(_ menu: NSMenu, _ title: String, _ symbol: String, _ action: Selector,
                                 _ representedObject: Any, enabled: Bool) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.target = self
        item.representedObject = representedObject
        item.isEnabled = enabled
        return item
    }

    @objc private func openWorkspace(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? WorkspaceChoice else { return }
        onExplorerAction?(.open(choice))
    }

    @objc private func newWorkspace(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        createWorkspace(in: id)
    }

    func createWorkspace(in id: String) {
        editWorkspace(nil, in: id)
    }

    @objc private func renameWorkspace(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? WorkspaceChoice, let remote = choice.remote else { return }
        editWorkspace(remote, in: remote.organizationID)
    }

    private func editWorkspace(_ remote: AccountWorkspace?, in id: String) {
        guard let library = explorerLibrary, !library.offline,
              let group = library.profile.managedOrganization(id) else { return }
        let alert = NSAlert()
        alert.messageText = remote == nil ? "새 워크스페이스" : "워크스페이스 이름 변경"
        let organization = library.profile.organizationTitle(group)
        if remote == nil && group.id != library.profile.personalOrganizationID {
            alert.informativeText = "‘\(organization)’ 조직의 모든 멤버가 이 공간의 문서와 첨부 파일을 보고 편집할 수 있습니다."
        } else {
            alert.informativeText = "조직 · " + organization
        }
        let name = alert.workspaceInput("워크스페이스 이름", value: remote?.name ?? "")
        alert.addButton(withTitle: remote == nil ? "만들기" : "저장")
        alert.addButton(withTitle: "취소")
        name.selectText(nil)
        while alert.runModal() == .alertFirstButtonReturn {
            guard explorerLibrary === library, !library.offline,
                  library.profile.managedOrganization(id) == group else { return }
            let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if title == remote?.name { return }
            if let message = validationMessage(for: title, organization: id, excluding: remote?.id) {
                alert.informativeText = organization + " · " + message
                name.selectText(nil)
                continue
            }
            if let remote { onExplorerAction?(.rename(remote, title)) }
            else { onExplorerAction?(.create(title, id)) }
            return
        }
    }

    func validationMessage(for name: String, organization: String, excluding id: String?) -> String? {
        guard WorkspaceLibrary.isValidName(name) else { return "다른 이름을 입력해 주세요." }
        guard let library = explorerLibrary else { return "다시 로그인해 주세요." }
        let key = name.workspaceNameKey
        let duplicate = library.choices.contains {
            $0.organizationID == organization && $0.name.workspaceNameKey == key && (id == nil || $0.remote?.id != id)
        }
        if duplicate || library.trash.contains(where: { $0.organizationID == organization && $0.name.workspaceNameKey == key }) {
            return "휴지통을 포함해 같은 이름이 있습니다."
        }
        return nil
    }

    @objc private func confirmTrash(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? WorkspaceChoice, let remote = choice.remote,
              !choice.isDefault, let library = explorerLibrary, !library.offline,
              let group = library.profile.managedOrganization(remote.organizationID) else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(remote.name)’ 워크스페이스를 휴지통으로 옮길까요?"
        let organization = library.profile.organizationTitle(group)
        alert.informativeText = "문서와 첨부 파일도 함께 이동합니다. ‘\(organization)’ 조직의 모든 멤버에게 적용되며 휴지통에서 복원할 수 있습니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "휴지통으로 이동").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn, explorerLibrary === library, !library.offline,
              library.profile.managedOrganization(group.id) == group else { return }
        onExplorerAction?(.moveToTrash(remote))
    }

    @objc private func showTrash(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let library = explorerLibrary, !library.offline,
              let group = library.profile.managedOrganization(id) else { return }
        let deleted = library.trash.filter { $0.organizationID == group.id }
        let alert = NSAlert()
        alert.messageText = library.profile.organizationTitle(group) + " · 워크스페이스 휴지통"
        guard !deleted.isEmpty else {
            alert.informativeText = "휴지통이 비어 있습니다."
            alert.addButton(withTitle: "닫기")
            alert.runModal()
            return
        }
        alert.informativeText = "문서와 첨부 파일을 함께 복원할 워크스페이스를 선택하세요."
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 286, height: 26))
        picker.font = .r6Font()
        picker.setAccessibilityLabel("복원할 워크스페이스")
        for remote in deleted {
            let item = NSMenuItem(title: remote.name, action: nil, keyEquivalent: "")
            item.representedObject = remote
            picker.menu?.addItem(item)
        }
        picker.selectItem(at: 0)
        alert.accessoryView = picker
        alert.addButton(withTitle: "복원")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn, explorerLibrary === library, !library.offline,
              library.profile.managedOrganization(id) == group,
              let selected = picker.selectedItem?.representedObject as? AccountWorkspace,
              selected.organizationID == id, library.trash.contains(selected) else { return }
        onExplorerAction?(.restore(selected))
    }
}
