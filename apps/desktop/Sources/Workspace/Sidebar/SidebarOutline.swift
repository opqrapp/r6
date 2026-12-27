import AppKit

class SidebarOutline: NSOutlineView {
    enum Activation { case click, doubleClick, enter, space }

    private(set) var hasFocus = false
    private var hovered = false
    var showsGuides: Bool { hovered || hasFocus }

    func install(in scroll: NSScrollView, columnID: String, label: String) {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = self

        let column = NSTableColumn(identifier: .init(columnID))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        addTableColumn(column)
        outlineTableColumn = column
        autoresizesOutlineColumn = false
        headerView = nil
        style = .fullWidth
        intercellSpacing = .zero
        backgroundColor = .clear
        rowHeight = SidebarLayout.rowHeight
        indentationPerLevel = SidebarLayout.indent
        allowsEmptySelection = true
        setAccessibilityLabel(label)
        target = self
        action = #selector(click)
        doubleAction = #selector(doubleClick)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseEnteredAndExited,
                                                             .activeInKeyWindow], owner: self, userInfo: nil))
    }

    func makeSidebarRow(owner: NSView) -> SidebarRowView {
        let row = makeView(withIdentifier: SidebarRowView.key, owner: owner) as? SidebarRowView ?? SidebarRowView()
        row.identifier = SidebarRowView.key
        row.tree = self
        return row
    }

    func node(at row: Int) -> Any? {
        guard row >= 0, row < numberOfRows else { return nil }
        return item(atRow: row)
    }

    func revealName(at row: Int) {
        scrollRowToVisible(row)
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        guard row >= 0, row < numberOfRows else { return .zero }
        var frame = super.frameOfOutlineCell(atRow: row)
        guard !frame.isEmpty else { return frame }
        frame.origin.x = SidebarLayout.disclosureX + CGFloat(level(forRow: row)) * indentationPerLevel - frame.width / 2
        return frame
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, row >= 0, row < numberOfRows else { return frame }
        frame.origin.x = SidebarLayout.leading + CGFloat(level(forRow: row)) * indentationPerLevel
        frame.size.width = max(0, bounds.maxX - 6 - frame.minX)
        return frame
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        if !rows.isEmpty { addCursorRect(rows, cursor: .pointingHand) }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        if !hasFocus { refreshRows() }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        if !hasFocus { refreshRows() }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        hasFocus = true
        refreshRows()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        hasFocus = false
        refreshRows()
        return true
    }

    private func refreshRows() {
        enumerateAvailableRowViews { row, _ in (row as? SidebarRowView)?.updateHighlight() }
    }

    @objc private func click() {
        activate(row: clickedRow, by: .click)
    }

    @objc private func doubleClick() {
        activate(row: clickedRow, by: .doubleClick)
    }

    func activate(row: Int, by input: Activation) {
        guard input == .click || input == .enter, let node = node(at: row), isExpandable(node) else { return }
        toggleBranch(node)
    }

    func toggleBranch(_ node: Any) {
        assert(isExpandable(node))
        if isItemExpanded(node) { collapseItem(node) }
        else { expandItem(node) }
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76: activate(row: selectedRow, by: .enter)
        case 49: activate(row: selectedRow, by: .space)
        case 123: moveToParent()
        case 124: moveToChild()
        case 125: moveVertically(forward: true)
        case 126: moveVertically(forward: false)
        default: super.keyDown(with: event)
        }
    }

    private func moveToParent() {
        guard let node = node(at: selectedRow) else { return }
        if isItemExpanded(node) { collapseItem(node) }
        else if let parent = parent(forItem: node) { focus(row(forItem: parent)) }
    }

    private func moveToChild() {
        guard let node = node(at: selectedRow), isExpandable(node) else { return }
        if !isItemExpanded(node) { expandItem(node) }
        else if numberOfChildren(ofItem: node) > 0 { focus(selectedRow + 1) }
    }

    private func moveVertically(forward: Bool) {
        var index = selectedRow == -1 && !forward ? numberOfRows : selectedRow
        while forward ? index < numberOfRows - 1 : index > 0 {
            index += forward ? 1 : -1
            if !(item(atRow: index) is SidebarNotice) { focus(index); return }
        }
    }

    private func focus(_ row: Int) {
        guard row >= 0, row < numberOfRows, !(item(atRow: row) is SidebarNotice) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        revealName(at: row)
    }
}
