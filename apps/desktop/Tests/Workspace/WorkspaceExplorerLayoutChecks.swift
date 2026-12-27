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
    let panes = panel.explorer
    panes.setOpen(panes.treeHeader, true)
    panes.setOpen(panes.pinHeader, true)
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
            precondition(label.font == .r6Font(ofSize: 13) && label.textColor == .labelColor)
            checkAppFont(label.font, size: 13, hangul: "NanumSquareNeo-bRg")
        }
    }

    let pin = panel.list.view(atColumn: 0, row: 0, makeIfNecessary: true)!
    checkRow(pin, title: doc.name, iconX: 25)
    checkRow(cell(0), title: personal.name, iconX: 25)
    checkRow(cell(1), title: space.name, iconX: 35)
    checkRow(cell(2), title: doc.name, iconX: 45)
    checkRow(cell(3), title: team.name, iconX: 25)
    precondition(frame(pin).minY == frame(panes.pinHeader).maxY)
    precondition(frame(cell(0)).minY == frame(panes.treeHeader).maxY)
    for row in 1...3 { precondition(frame(cell(row)).minY == frame(cell(row - 1)).maxY) }
    let arrow = tree.convert(tree.frameOfOutlineCell(atRow: 1), to: panel)
    precondition(abs(arrow.midY - frame(cell(1)).midY) <= 0.5 && arrow.maxX <= frame(cell(1)).minX)
    checkExplorerGestures(panes)

    panel.tree.activate(row: 0)
    panel.layoutSubtreeIfNeeded()
    precondition(tree.numberOfRows == 2 && frame(cell(1)).minY == frame(cell(0)).maxY)
    print("조직·공간·문서와 바로가기 정렬, 패널 접기·이동·높이 복원 통과")
}

@MainActor
private func checkExplorerGestures(_ panes: ExplorerPanes) {
    let header = panes.pinHeader
    let divider = panes.divider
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

    precondition(!header.isFirst && !divider.isHidden && original == 88)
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

    let target = panes.treeHeader.frame.midY
    header.mouseDown(with: mouse(.leftMouseDown, header.frame.midY))
    header.mouseDragged(with: mouse(.leftMouseDragged, target))
    panes.layoutSubtreeIfNeeded()
    precondition(!header.isFirst && header.frame.minY > target)
    header.mouseUp(with: mouse(.leftMouseUp, target))
    panes.layoutSubtreeIfNeeded()
    precondition(header.isFirst && header.frame.minY == 0 && scroll.frame.height == original + 22)
    precondition(window.firstResponder === focus)
    header.performClick(nil)
    panes.layoutSubtreeIfNeeded()
    precondition(divider.isHidden && scroll.isHidden && panes.treeHeader.frame.minY == 23)
    panes.treeHeader.performClick(nil)
    panes.layoutSubtreeIfNeeded()
    precondition(panes.tree.isHidden && !header.isHidden && !panes.treeHeader.isHidden)
    let copy = ExplorerPanes(name: "복원")
    precondition(copy.pinHeader.isFirst && !copy.pinHeader.expanded && !copy.treeHeader.expanded)
    copy.setOpen(copy.treeHeader, true)
    copy.setOpen(copy.pinHeader, true)
    copy.update(panes.list.items, current: nil)
    copy.layoutSubtreeIfNeeded()
    precondition(copy.list.enclosingScrollView!.frame.height == original + 22)

    panes.treeHeader.performClick(nil)
    header.performClick(nil)
    panes.layoutSubtreeIfNeeded()
    precondition(tree.isItemExpanded(root) && panes.tree.selection == selection && tree.numberOfRows == 4)
    precondition(scroll.frame.height == original + 22)
    precondition(divider.accessibilityPerformDecrement())
    header.onMove?()
    panes.layoutSubtreeIfNeeded()
    precondition(!header.isFirst && scroll.frame.height == original)
}
