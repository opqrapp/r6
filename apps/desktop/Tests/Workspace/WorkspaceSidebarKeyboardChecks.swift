import AppKit

@MainActor
func checkSidebarKeyboard() {
    let sidebar = WorkspaceSidebar(name: "개인")
    let window = NSWindow(contentRect: sidebar.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = sidebar
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let tree = sidebar.tree
    let folder = WorkspaceEntry(id: "f", parent: nil, name: "모음", kind: .folder)
    let doc = WorkspaceEntry(id: "d", parent: folder.id, name: "금요일", kind: .document)
    let other = WorkspaceEntry(id: "p", parent: nil, name: "월요일", kind: .document)
    sidebar.reload([folder, doc, other], currentID: doc.id, selectID: doc.id)
    sidebar.layoutSubtreeIfNeeded()
    window.makeFirstResponder(tree)

    func key(_ code: UInt16, _ value: String) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: value,
                                     charactersIgnoringModifiers: value, isARepeat: false, keyCode: code)!
        tree.keyDown(with: event)
    }
    func row(_ index: Int) -> SidebarRowView {
        tree.rowView(atRow: index, makeIfNecessary: true) as! SidebarRowView
    }
    var opened: [String] = []
    sidebar.onAction = { action, item in
        guard action == .open, let item else { preconditionFailure() }
        opened.append(item.id)
        window.makeFirstResponder(nil)
        sidebar.activateDocument(item.id)
    }

    key(123, "\u{F702}") // parent
    precondition(sidebar.selection == folder && row(1).current)
    key(124, "\u{F703}") // first child
    precondition(sidebar.selection == doc)
    key(125, "\u{F701}")
    precondition(sidebar.selection == other && opened.isEmpty && row(1).current && !row(2).current)
    let cell = row(2).view(atColumn: 0) as! SidebarCell
    let menu = cell.subviews.compactMap { $0 as? WorkspaceButton }.first!
    precondition(!menu.isHidden && menu.toolTip == "월요일 작업" && tree.row(for: menu) == 2)
    key(49, " ")
    precondition(opened == [other.id] && window.firstResponder === tree && row(2).current && !row(1).current)
    key(126, "\u{F700}")
    precondition(sidebar.selection == doc && row(2).current && opened == [other.id])
    if !NSWorkspace.shared.isVoiceOverEnabled { precondition(menu.isHidden) }

    let team = AccountOrganization(id: "team", name: "팀", role: "member")
    let home = AccountOrganization(id: "home", name: "개인", role: "admin")
    let profile = AccountProfile(userID: "u", email: "u@example.invalid", personalOrganizationID: home.id,
                                 organizations: [team, home])
    let remote = WorkspaceChoice(id: "a", name: "프로젝트", organizationID: team.id,
                                 remote: nil, copy: nil, isDefault: false)
    let local = WorkspaceChoice(id: "b", name: "노트", organizationID: home.id,
                                remote: nil, copy: nil, isDefault: true)
    sidebar.configure(profile: profile, choices: [local, remote], currentID: local.id, offline: false)
    sidebar.revealOrganization(team.id)
    key(124, "\u{F703}")
    key(124, "\u{F703}")
    precondition(tree.selectedRow == 1 && tree.item(atRow: 2) is SidebarNotice)
    key(124, "\u{F703}")
    precondition(tree.selectedRow == 1)
    key(125, "\u{F701}")
    precondition(tree.selectedRow == 3)
    key(126, "\u{F700}")
    precondition(tree.selectedRow == 1)
    sidebar.setPreview([other], for: remote.id)
    var requested = false
    sidebar.onSpaceAction = { choice, action, entry, keepFocus in
        precondition(choice.id == remote.id && action == .open && entry == other && keepFocus)
        requested = true
    }
    key(124, "\u{F703}")
    key(49, " ")
    precondition(requested && window.firstResponder === tree)
    print("탐색기 부모·자식과 안내 건너뛰기, 현재 문서 표시, 키보드 작업 메뉴와 Space 포커스 통과")
}
