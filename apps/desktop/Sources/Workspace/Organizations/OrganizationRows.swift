import AppKit

extension OrganizationSidebar: NSTableViewDataSource, NSTableViewDelegate {
    func install(_ table: NSTableView, in scroll: NSScrollView, name: String, height: CGFloat) {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = table === directory ? .inset : .plain
        table.selectionHighlightStyle = table === directory ? .regular : .none
        table.intercellSpacing = .zero
        table.rowHeight = height
        table.allowsEmptySelection = table !== directory
        table.setAccessibilityLabel(name)
        let column = NSTableColumn(identifier: .init(name))
        column.minWidth = 0
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        addSubview(scroll)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === directory ? groups.count : members.count
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        tableView === directory && directory.isEnabled && groups.indices.contains(row)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard notification.object as? NSTableView === directory, directory.isEnabled,
              groups.indices.contains(directory.selectedRow) else { return }
        let group = groups[directory.selectedRow]
        if group != selected { panel?.onExplorerAction?(.organization(group.id)) }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let profile = panel?.explorerLibrary?.profile else { return nil }
        if tableView === directory {
            guard groups.indices.contains(row) else { return nil }
            let group = groups[row]
            return OrganizationCell(group, profile: profile)
        }
        guard members.indices.contains(row) else { return nil }
        let person = members[row]
        let me = person.userID == profile.userID
        let cell = OrganizationMemberCell(person, in: members, ownEmail: me ? profile.email : nil)
        if canManage && !me && person.role == "member" {
            cell.allowRemoval(enabled: canChange) { [weak self] in self?.confirmRemoval(person) }
        }
        return cell
    }
}

private final class OrganizationCell: NSTableCellView {
    private let role = NSTextField(labelWithString: "")

    init(_ group: AccountOrganization, profile: AccountProfile) {
        super.init(frame: .zero)
        let personal = profile.personalOrganizationID == group.id
        let title = profile.organizationTitle(group)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: personal ? "person" : "building.2", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        let label = NSTextField(labelWithString: title)
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 13, weight: .medium)
        role.stringValue = group.role == "admin" ? "관리자" : "멤버"
        role.alignment = .right
        role.textColor = .secondaryLabelColor
        role.font = .systemFont(ofSize: 11)
        textField = label
        imageView = icon
        for view in [label, icon, role] { addSubview(view) }
        toolTip = "\(title) · \(role.stringValue)"
        setAccessibilityLabel(toolTip)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        imageView?.frame = NSRect(x: 0, y: bounds.midY - 9, width: 18, height: 18)
        role.frame = NSRect(x: bounds.maxX - 41, y: bounds.midY - 8, width: 39, height: 16)
        textField?.frame = NSRect(x: 24, y: bounds.midY - 9, width: max(0, role.frame.minX - 29), height: 18)
    }
}

private final class OrganizationMemberCell: NSTableCellView {
    private let detail = NSTextField(labelWithString: "")
    private let person: PresencePerson
    private let remove = WorkspaceButton()
    private var onRemove: (() -> Void)?

    init(_ member: OrganizationMember, in members: [OrganizationMember], ownEmail: String?) {
        let title = member.accountLabel(in: members, email: ownEmail)
        person = PresencePerson(clientID: member.userID, userID: member.userID, email: ownEmail ?? member.email, role: nil)
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: title)
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 12, weight: .medium)
        textField = label
        detail.stringValue = (member.role == "admin" ? "관리자" : "멤버") + (ownEmail == nil ? "" : " · 나")
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 11)
        addSubview(label)
        addSubview(detail)
        toolTip = "\(title) · \(detail.stringValue)"
        remove.toolTip = "\(title) 조직에서 내보내기"
        setAccessibilityLabel(toolTip)
    }

    required init?(coder: NSCoder) { nil }

    func allowRemoval(enabled: Bool, _ action: @escaping () -> Void) {
        onRemove = action
        remove.isEnabled = enabled
        remove.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
        remove.isBordered = false
        remove.imagePosition = .imageOnly
        remove.contentTintColor = .secondaryLabelColor
        remove.setAccessibilityLabel(remove.toolTip)
        remove.target = self
        remove.action = #selector(removePerson)
        addSubview(remove)
    }

    @objc private func removePerson() { onRemove?() }

    override func layout() {
        super.layout()
        remove.frame = NSRect(x: bounds.maxX - 35, y: bounds.midY - 13, width: 26, height: 26)
        let end = onRemove == nil ? bounds.maxX - 12 : remove.frame.minX - 3
        let width = max(0, end - 48)
        textField?.frame = NSRect(x: 48, y: bounds.midY, width: width, height: 17)
        detail.frame = NSRect(x: 48, y: bounds.midY - 16, width: width, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        person.drawBadge(in: NSRect(x: 14, y: bounds.midY - 13, width: 26, height: 26))
    }
}
