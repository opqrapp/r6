import AppKit

@MainActor
func checkExplorerLayout(_ panel: NavigationSidebar) {
    let personal = AccountOrganization(id: "home", name: "개인", role: "admin")
    let team = AccountOrganization(id: "team", name: "제작팀", role: "admin")
    let profile = AccountProfile(userID: "u", email: "u@example.invalid", personalOrganizationID: personal.id,
                                 organizations: [personal, team])
    let space = WorkspaceChoice(id: "a", name: "자료", organizationID: personal.id, remote: nil, copy: nil,
                                isDefault: true)
    let doc = WorkspaceEntry(id: "d", parent: nil, name: "회의록", kind: .document)
    panel.tree.configure(profile: profile, choices: [space], currentID: space.id, offline: false)
    panel.tree.reload([doc], currentID: doc.id, selectID: doc.id)
    panel.update([SidebarDestination(target: .document(doc.id), documentID: doc.id, title: doc.name, path: "")])
    panel.render()
    let owner = panel.controller!
    owner.showPanel(.pins)
    owner.movePanel(.favorites, to: .split(.pins, above: false))
    panel.window!.contentView!.layoutSubtreeIfNeeded()

    let tree = panel.tree.tree
    func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: panel) }
    func cell(_ row: Int) -> SidebarCell {
        tree.view(atColumn: 0, row: row, makeIfNecessary: true) as! SidebarCell
    }
    func checkRow(_ view: NSView, title: String, iconX: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let icon = view.subviews.compactMap { $0 as? NSImageView }.first!
        let label = view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == title }!
        precondition(!view.isHiddenOrHasHiddenAncestor && icon.image != nil)
        precondition(frame(view).height == 22 && frame(icon).minX == iconX && frame(label).minX == iconX + 20)
        if view is SidebarCell && iconX == 25 {
            precondition(label.font == .r6Font(ofSize: 13) && label.textColor == .padoInk)
            checkAppFont(label.font, size: 13, hangul: "NanumSquareNeo-bRg")
        }
    }

    let pin = panel.list.view(atColumn: 0, row: 0, makeIfNecessary: true)!
    checkRow(pin, title: doc.name, iconX: 25)
    checkRow(cell(0), title: personal.name, iconX: 25)
    checkRow(cell(1), title: space.name, iconX: 35)
    checkRow(cell(2), title: doc.name, iconX: 45)
    checkRow(cell(3), title: team.name, iconX: 25)
    precondition(frame(pin).minY == frame(panel.favorites).minY)
    precondition(frame(cell(0)).minY == frame(panel.tree).minY)
    for row in 1...3 { precondition(frame(cell(row)).minY == frame(cell(row - 1)).maxY) }
    let arrow = tree.convert(tree.frameOfOutlineCell(atRow: 1), to: panel)
    precondition(abs(arrow.midY - frame(cell(1)).midY) <= 0.5 && arrow.maxX <= frame(cell(1)).minX)
    checkExplorerGestures(owner)

    panel.tree.activate(row: 0)
    panel.layoutSubtreeIfNeeded()
    precondition(tree.numberOfRows == 2 && frame(cell(1)).minY == frame(cell(0)).maxY)
    print("조직·공간·문서와 즐겨찾기 정렬, 패널 접기·이동·높이 복원 통과")
}

@MainActor
private func checkExplorerGestures(_ owner: WorkspaceWindow) {
    let panes = owner.panel
    let layout = owner.paneLayout
    let divider = panes.subviews.compactMap { $0 as? ExplorerDivider }.first!
    let scroll = panes.list.enclosingScrollView!
    let window = panes.window!
    let focus = window.firstResponder
    let selection = panes.tree.selection
    let original = scroll.frame.height
    let tree = panes.tree.tree
    let root = tree.item(atRow: 0) as! SidebarOrganization
    let expand = panes.tree.onExpand
    let collapse = panes.tree.onCollapse
    panes.tree.onExpand = { _ in preconditionFailure("패널 조작이 워크스페이스를 다시 읽음") }
    panes.tree.onCollapse = { _ in preconditionFailure("패널 조작이 트리 가지를 접음") }
    defer {
        panes.tree.onExpand = expand
        panes.tree.onCollapse = collapse
    }
    func mouse(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
        let point = panes.convert(NSPoint(x: 36, y: y), to: nil)
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                 clickCount: 1, pressure: 1)!
    }

    precondition(owner.sidebarModes(.right) == [.pins, .favorites] && original > 0)
    let start = divider.frame.midY
    divider.mouseDown(with: mouse(.leftMouseDown, start))
    divider.mouseDragged(with: mouse(.leftMouseDragged, start - 35))
    panes.layoutSubtreeIfNeeded()
    precondition(scroll.frame.height == original + 35)
    divider.cancelOperation(nil)
    panes.layoutSubtreeIfNeeded()
    precondition(scroll.frame.height == original)
    divider.mouseDown(with: mouse(.leftMouseDown, start))
    divider.mouseDragged(with: mouse(.leftMouseDragged, start - 22))
    divider.mouseUp(with: mouse(.leftMouseUp, start - 22))
    panes.layoutSubtreeIfNeeded()
    precondition(scroll.frame.height == original + 22)

    owner.movePanel(.favorites, to: .split(.pins, above: true))
    panes.layoutSubtreeIfNeeded()
    precondition(owner.sidebarModes(.right) == [.favorites, .pins])
    precondition(scroll.frame.height == original + 22 && window.firstResponder === focus)
    owner.movePanel(.favorites, to: .full(.left))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(owner.sidebarModes(.right) == [.pins] && owner.sidebarModes(.left) == [.favorites])
    precondition(panes.favorites.superview === owner.panelHost(.favorites) && panes.tree.superview === panes)
    let headers = owner.panelHost(.favorites).subviews.compactMap { $0 as? SidebarPanelHeader }
    precondition(headers.contains { $0.grip.mode == .favorites && !$0.isHidden })
    owner.hidePanel(.pins)
    precondition(owner.isPanelVisible(.favorites) && !scroll.isHiddenOrHasHiddenAncestor)
    owner.showPanel(.pins)
    precondition(tree.isItemExpanded(root) && panes.tree.selection == selection && tree.numberOfRows == 4)
    precondition(owner.paneLayout == layout)
}
