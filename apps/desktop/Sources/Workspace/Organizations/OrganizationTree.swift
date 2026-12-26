import AppKit

final class OrganizationTree: NSOutlineView {
    private weak var sidebar: OrganizationSidebar?
    private var pending: Position?
    private var lastOrigin: CGFloat = 0

    func install(in scroll: NSScrollView, sidebar: OrganizationSidebar) {
        self.sidebar = sidebar
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let column = NSTableColumn(identifier: .init("organization"))
        column.minWidth = 0
        addTableColumn(column)
        outlineTableColumn = column
        headerView = nil
        backgroundColor = .clear
        style = .inset
        rowHeight = 26
        indentationPerLevel = 16
        intercellSpacing = .zero
        allowsEmptySelection = true
        setAccessibilityLabel("내 조직과 멤버")
        dataSource = sidebar
        delegate = sidebar
        target = self
        action = #selector(toggleBranch)
        scroll.documentView = self
    }

    @objc private func toggleBranch() {
        guard clickedRow >= 0, let branch = item(atRow: clickedRow) as? OrganizationBranch,
              isExpandable(branch) else { return }
        if isItemExpanded(branch) { collapseItem(branch) }
        else { expandItem(branch) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) else { return nil }
        if let branch = item as? OrganizationBranch { return sidebar?.menu(for: branch.group) }
        guard let branch = parent(forItem: item) as? OrganizationBranch else { return nil }
        if let agent = item as? OrganizationAgent { return sidebar?.menu(for: branch.group, agent: agent) }
        guard let person = item as? OrganizationPerson else { return nil }
        return sidebar?.menu(for: branch.group, member: person.member)
    }

    func clear() {
        pending = nil
        reloadData()
        scroll(.zero)
    }

    // A refresh temporarily removes all members. Keep only IDs while permissions are rechecked.
    private enum Position {
        case bottom
        case row(group: String, member: String?, index: Int, offset: CGFloat)
    }

    private func position() -> Position? {
        let visible = visibleRect
        guard visible.minY > 0, numberOfRows > 0 else { return nil }
        if visible.maxY >= rect(ofRow: numberOfRows - 1).maxY { return .bottom }
        let row = rows(in: visible).location
        guard row < numberOfRows, let item = item(atRow: row),
              let branch = (item as? OrganizationBranch) ?? (parent(forItem: item) as? OrganizationBranch)
        else { return nil }
        let user = (item as? OrganizationPerson)?.member.userID ?? (item as? OrganizationAgent)?.id
        return .row(group: branch.group.id, member: user, index: childIndex(forItem: item),
                    offset: visible.minY - rect(ofRow: row).minY)
    }

    func update(_ change: () -> Void) {
        if lastOrigin != visibleRect.minY { pending = nil }
        let anchor = pending ?? position()
        change()
        guard let anchor, let sidebar, numberOfRows > 0 else { return }
        pending = sidebar.branches.contains { $0.reading != nil } ? anchor : nil
        switch anchor {
        case .bottom:
            scrollRowToVisible(numberOfRows - 1)
        case let .row(group, user, index, offset):
            guard let branch = sidebar.branches.first(where: { $0.group.id == group }) else {
                pending = nil
                return
            }
            var row = row(forItem: branch)
            if let user, isItemExpanded(branch), !branch.people.isEmpty {
                let person = branch.people.firstIndex { $0.member.userID == user }
                let agent = branch.agents.firstIndex { $0.id == user }.map { $0 + branch.people.count }
                let found = person ?? agent ?? min(index, branch.childCount - 1)
                row = self.row(forItem: branch.child(found))
            }
            if row >= 0 { scroll(NSPoint(x: 0, y: rect(ofRow: row).minY + offset)) }
        }
        lastOrigin = visibleRect.minY
    }
}
