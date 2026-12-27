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
    panel.window?.contentView?.layoutSubtreeIfNeeded()

    let tree = panel.tree.tree
    func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: panel) }
    func cell(_ row: Int) -> SidebarCell {
        tree.view(atColumn: 0, row: row, makeIfNecessary: true) as! SidebarCell
    }
    func checkDivider(in view: NSView, below previous: NSView, above next: NSView, gap: CGFloat) {
        let line = view.subviews.compactMap { $0 as? NSBox }.first { $0.boxType == .separator }!
        let bottom = frame(previous).maxY
        precondition(frame(next).minY - bottom == gap)
        precondition(frame(line).minX == 16 && frame(line).maxX == panel.bounds.width - 16)
        precondition(!line.isHiddenOrHasHiddenAncestor && abs(frame(line).midY - bottom - gap / 2) <= 0.5)
    }
    func checkRow(_ view: NSView, title: String, iconX: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let icon = view.subviews.compactMap { $0 as? NSImageView }.first!
        let label = view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == title }!
        precondition(!view.isHiddenOrHasHiddenAncestor && icon.image != nil)
        precondition(frame(view).height == 26 && frame(icon).minX == iconX && frame(label).minX == iconX + 24)
        if iconX == 16 {
            precondition(label.font == .r6Font(ofSize: 13, weight: .semibold) && label.textColor == .labelColor)
            checkAppFont(label.font, size: 13, hangul: "NanumSquareNeo-cBd")
        }
    }

    let header = panel.subviews.compactMap { $0 as? SidebarCell }.first!
    let button = panel.subviews.compactMap { $0 as? NSButton }.first { $0.title == "바로가기" }!
    let pin = panel.list.view(atColumn: 0, row: 0, makeIfNecessary: true)!
    checkRow(header, title: "바로가기", iconX: 16)
    checkRow(pin, title: doc.name, iconX: 29)
    checkRow(cell(0), title: personal.name, iconX: 16)
    checkRow(cell(1), title: space.name, iconX: 29)
    checkRow(cell(2), title: doc.name, iconX: 42)
    checkRow(cell(3), title: team.name, iconX: 16)
    precondition(frame(pin).minY == frame(header).maxY)
    precondition(frame(cell(1)).minY == frame(cell(0)).maxY)
    checkDivider(in: panel, below: pin, above: cell(0), gap: 12)
    checkDivider(in: tree.rowView(atRow: 3, makeIfNecessary: true)!, below: cell(2), above: cell(3), gap: 8)
    let arrow = tree.convert(tree.frameOfOutlineCell(atRow: 3), to: panel)
    precondition(abs(arrow.midY - frame(cell(3)).midY) <= 0.5)

    button.performClick(nil)
    panel.tree.activate(row: 0)
    panel.layoutSubtreeIfNeeded()
    precondition(panel.list.isHiddenOrHasHiddenAncestor && tree.numberOfRows == 2)
    checkDivider(in: panel, below: header, above: cell(0), gap: 12)
    checkDivider(in: tree.rowView(atRow: 1, makeIfNecessary: true)!, below: cell(0), above: cell(1), gap: 8)
    print("바로가기와 조직 제목·하위 항목 정렬, 구분선과 접기 간격 통과")
}
