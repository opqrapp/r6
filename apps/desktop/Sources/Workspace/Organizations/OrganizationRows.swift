import AppKit

extension OrganizationSidebar: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ tree: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return branches.count + (creatingGroup ? 1 : 0) }
        guard let branch = item as? OrganizationBranch, !offline else { return 0 }
        return branch.childCount + (draft?.index(in: branch) == nil ? 0 : 1)
    }

    func outlineView(_ tree: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let branch = item as? OrganizationBranch else {
            if let draft, creatingGroup {
                if index == 0 { return draft }
                return branches[index - 1]
            }
            return branches[index]
        }
        if let draft, let position = draft.index(in: branch), index >= position {
            if index == position { return draft }
            return branch.child(index - 1)
        }
        return branch.child(index)
    }

    func outlineView(_ tree: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? OrganizationDraft)?.height(in: tree) ?? SidebarLayout.rowHeight
    }

    func outlineView(_ tree: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !offline && item is OrganizationBranch
    }

    func outlineView(_ tree: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarNotice)
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        tree.makeSidebarRow(owner: self)
    }

    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? SidebarRowView)?.updateHighlight()
    }

    func outlineView(_ tree: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        if let draft = item as? OrganizationDraft { return draft.editor }
        let cell = tree.makeView(withIdentifier: OrganizationCell.key, owner: self) as? OrganizationCell
            ?? OrganizationCell()
        cell.setMenu(nil)
        if let branch = item as? OrganizationBranch {
            let group = branch.group
            let bots = branch.agents.isEmpty ? "" : " · AI \(branch.agents.count)"
            let count = branch.people.isEmpty ? "" : "(\(branch.people.count)명\(bots))"
            cell.showOrganization(title(for: group), personal: branch.personal)
            cell.setDetail(count, afterTitle: true)
            if canChange(group) { cell.actions(in: self, group: group) }
        } else if let person = item as? OrganizationPerson,
                  let branch = tree.parent(forItem: person) as? OrganizationBranch,
                  let profile = panel?.explorerLibrary?.profile {
            let member = person.member
            let me = member.userID == profile.userID
            let email = me && !profile.email.isEmpty ? profile.email : nil
            let name = member.accountLabel(in: members(in: branch.group), email: email)
            var labels: [String] = []
            if member.role == "admin" { labels.append("관리자") }
            if me { labels.append("나") }
            cell.showLabel(name, symbol: "person.crop.circle")
            cell.setDetail(labels.joined(separator: " · "))
            if !me && member.role == "member" && canManage(branch.group) && canChange(branch.group) {
                cell.actions(in: self, group: branch.group, member: member)
            }
        } else if let agent = item as? OrganizationAgent,
                  let branch = tree.parent(forItem: agent) as? OrganizationBranch {
            cell.showLabel(agent.name, symbol: "sparkles")
            cell.setDetail("AI 에이전트")
            if canManage(branch.group) && canChange(branch.group) {
                cell.actions(in: self, group: branch.group, agent: agent)
            }
        } else if let notice = item as? SidebarNotice {
            cell.showNotice(notice)
            cell.setDetail("")
        } else {
            return nil
        }
        return cell
    }
}

private final class OrganizationCell: SidebarCell {
    private let detail = NSTextField(labelWithString: "")
    private var afterTitle = false

    override init() {
        super.init()
        detail.textColor = .secondaryLabelColor
        detail.font = .r6Font(ofSize: 11)
        detail.lineBreakMode = .byTruncatingTail
        addSubview(detail)
    }

    required init?(coder: NSCoder) { nil }

    func setDetail(_ text: String, afterTitle: Bool = false) {
        self.afterTitle = afterTitle
        detail.stringValue = text
        detail.isHidden = text.isEmpty
        guard !text.isEmpty, let title = textField?.stringValue else { return }
        toolTip = title + " " + text
        setAccessibilityLabel(toolTip)
    }

    func actions(in sidebar: OrganizationSidebar, group: AccountOrganization,
                 member: OrganizationMember? = nil, agent: OrganizationAgent? = nil) {
        setMenu { [weak sidebar] sender in
            let menu = sidebar?.menu(for: group, member: member, agent: agent)
            menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
        }
    }

    override func layout() {
        super.layout()
        guard !detail.isHidden, let textField else { return }
        let frame = textField.frame
        // Truncating fields need room for the cell insets even when the text fits exactly.
        let padding: CGFloat = 6
        let gap: CGFloat = 4
        let width = min(ceil(detail.intrinsicContentSize.width) + padding, max(0, frame.width - 32 - gap))
        let available = max(0, frame.width - width - gap)
        let titleWidth = afterTitle ? ceil(textField.intrinsicContentSize.width) + padding : available
        textField.frame.size.width = min(available, titleWidth)
        detail.frame = NSRect(x: textField.frame.maxX + gap, y: bounds.midY - 8, width: width, height: 16)
    }
}
