import AppKit

extension OrganizationSidebar: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ tree: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return branches.count }
        guard let branch = item as? OrganizationBranch, !branch.personal, !offline else { return 0 }
        return branch.childCount
    }

    func outlineView(_ tree: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let branch = item as? OrganizationBranch else { return branches[index] }
        return branch.child(index)
    }

    func outlineView(_ tree: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !offline && (item as? OrganizationBranch)?.personal == false
    }

    func outlineView(_ tree: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarNotice)
    }

    func outlineView(_ tree: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let cell = tree.makeView(withIdentifier: OrganizationCell.key, owner: self) as? OrganizationCell
            ?? OrganizationCell()
        if let branch = item as? OrganizationBranch {
            let group = branch.group
            let bots = branch.agents.isEmpty ? "" : " · AI \(branch.agents.count)"
            let count = branch.people.isEmpty ? "" : "(\(branch.people.count)명\(bots))"
            cell.configure(title(for: group), detail: branch.personal ? "· 나" : count, organization: true)
            if canChange(group) { cell.actions(in: self, group: group) }
        } else if let person = item as? OrganizationPerson,
                  let branch = tree.parent(forItem: person) as? OrganizationBranch,
                  let profile = panel?.explorerLibrary?.profile {
            let member = person.member
            let me = member.userID == profile.userID
            let name = member.accountLabel(in: members(in: branch.group), email: me ? profile.email : nil)
            var labels: [String] = []
            if member.role == "admin" { labels.append("관리자") }
            if me { labels.append("나") }
            cell.configure(name, detail: labels.joined(separator: " · "))
            if !me && member.role == "member" && canManage(branch.group) && canChange(branch.group) {
                cell.actions(in: self, group: branch.group, member: member)
            }
        } else if let agent = item as? OrganizationAgent,
                  let branch = tree.parent(forItem: agent) as? OrganizationBranch {
            cell.configure(agent.name, detail: "AI 에이전트")
            if canManage(branch.group) && canChange(branch.group) {
                cell.actions(in: self, group: branch.group, agent: agent)
            }
        } else if let notice = item as? SidebarNotice {
            cell.configure(notice.text, detail: "")
            cell.textField?.textColor = notice.failed ? .systemRed : .secondaryLabelColor
        } else {
            return nil
        }
        return cell
    }
}

private final class OrganizationCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("OrganizationCell")

    private let detail = NSTextField(labelWithString: "")
    private let more = WorkspaceButton()
    private var onMenu: (() -> NSMenu?)?
    private var organization = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 180, height: 26))
        identifier = Self.key
        clipsToBounds = true
        let label = NSTextField(labelWithString: "")
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingMiddle
        textField = label
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 11)
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        more.imagePosition = .imageOnly
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.target = self
        more.action = #selector(openMenu)
        for view in [label, detail, more] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ title: String, detail info: String, organization: Bool = false) {
        self.organization = organization
        textField?.stringValue = title
        textField?.textColor = .labelColor
        textField?.font = organization ? .systemFont(ofSize: 13, weight: .semibold) : .systemFont(ofSize: 12)
        detail.stringValue = info
        toolTip = info.isEmpty ? title : title + " " + info
        setAccessibilityLabel(toolTip)
        more.isHidden = true
        more.toolTip = nil
        more.setAccessibilityLabel(nil)
        onMenu = nil
        needsLayout = true
    }

    func actions(in sidebar: OrganizationSidebar, group: AccountOrganization,
                 member: OrganizationMember? = nil, agent: OrganizationAgent? = nil) {
        more.isHidden = false
        more.toolTip = (textField?.stringValue ?? "") + " 작업"
        more.setAccessibilityLabel(more.toolTip)
        onMenu = { [weak sidebar] in sidebar?.menu(for: group, member: member, agent: agent) }
    }

    @objc private func openMenu() {
        onMenu?()?.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY), in: more)
    }

    override func layout() {
        super.layout()
        more.frame = NSRect(x: bounds.maxX - 24, y: bounds.midY - 12, width: 24, height: 24)
        let end = more.isHidden ? bounds.maxX - 4 : more.frame.minX - 3
        let detailWidth = detail.stringValue.isEmpty ? 0 : ceil(detail.intrinsicContentSize.width)
        let width = max(0, end - detailWidth - (detailWidth > 0 ? 5 : 0))
        textField?.frame = NSRect(x: 0, y: bounds.midY - 9, width: width, height: 18)
        var x = end - detailWidth
        if organization, let textField { x = min(x, ceil(textField.intrinsicContentSize.width) + 5) }
        detail.frame = NSRect(x: x, y: bounds.midY - 8, width: detailWidth, height: 16)
    }
}
