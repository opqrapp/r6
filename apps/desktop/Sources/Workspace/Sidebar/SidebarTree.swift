import AppKit

final class SidebarTree: NSOutlineView {
    static let disclosureInset: CGFloat = 23
    // Reserve space for a readable name and its trailing disclosure button at any depth.
    private static let revealWidth: CGFloat = 138

    weak var sidebar: WorkspaceSidebar?
    private(set) var reloadingItems = false
    private var lastRightEdge: CGFloat = 0
    private var rightEdge: CGFloat { enclosingScrollView?.contentView.bounds.maxX ?? visibleRect.maxX }

    func install(in owner: WorkspaceSidebar, scroll: NSScrollView) {
        scroll.frame = owner.bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = self
        owner.addSubview(scroll)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        addTableColumn(column)
        outlineTableColumn = column
        headerView = nil
        style = .fullWidth
        intercellSpacing = .zero
        backgroundColor = .clear
        rowHeight = SidebarLayout.rowHeight
        indentationPerLevel = SidebarLayout.indent
        allowsEmptySelection = true
        setAccessibilityLabel("파일 탐색기")
    }

    // AppKit can send expansion notifications while reloading an already expanded workspace.
    func reloadContents(of space: SidebarSpace? = nil) {
        reloadingItems = true
        defer { reloadingItems = false }
        if let space { reloadItem(space, reloadChildren: true) }
        else { reloadData() }
    }

    func rememberExpansion(of node: Any) {
        if let organization = node as? SidebarOrganization {
            organization.expandedSpaces = Set(organization.spaces.compactMap {
                isItemExpanded($0) ? $0.choice?.id : nil
            })
            return
        }
        let folder = node as? SidebarItem
        guard let space = (node as? SidebarSpace) ?? folder?.space, !space.items.isEmpty else { return }
        let parent = folder?.entry.id
        let expanded = Set((space.children[parent] ?? []).compactMap { child in
            isItemExpanded(child) ? child.entry.id : nil
        })
        space.expandedChildren[parent] = expanded.isEmpty ? nil : expanded
    }

    func restoreExpansion(of node: Any) {
        if let organization = node as? SidebarOrganization {
            for space in organization.spaces {
                guard let id = space.choice?.id, organization.expandedSpaces.contains(id) else { continue }
                expandItem(space)
            }
            organization.expandedSpaces.removeAll()
            return
        }
        let folder = node as? SidebarItem
        guard let space = (node as? SidebarSpace) ?? folder?.space, !space.items.isEmpty,
              let expanded = space.expandedChildren.removeValue(forKey: folder?.entry.id) else { return }
        for child in space.children[folder?.entry.id] ?? [] where expanded.contains(child.entry.id) {
            expandItem(child)
        }
    }

    func fitColumn() {
        guard let scroll = enclosingScrollView, let column = outlineTableColumn else { return }
        let depth = (0..<numberOfRows).reduce(0) { max($0, level(forRow: $1)) }
        let width = SidebarLayout.leading + CGFloat(depth) * indentationPerLevel + Self.revealWidth
        let shrinking = width < column.minWidth
        column.minWidth = width
        // Shrink the document view too, or a collapsed folder can leave every name offscreen.
        if shrinking { frame.size.width = scroll.contentSize.width }
        sizeLastColumnToFit()
        tile()
        window?.invalidateCursorRects(for: self)
    }

    func revealName(at row: Int) {
        let cell = frameOfCell(atColumn: 0, row: row)
        let left = max(0, cell.minX - 12)
        scrollToVisible(NSRect(x: left, y: cell.minY, width: cell.minX - left + Self.revealWidth, height: cell.height))
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        guard row >= 0, row < numberOfRows else { return .zero }
        var frame = super.frameOfOutlineCell(atRow: row)
        guard !frame.isEmpty else { return frame }
        frame.origin.x = rightEdge - Self.disclosureInset - frame.width / 2
        frame.origin.y += (rect(ofRow: row).height - rowHeight) / 2
        return frame
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, row >= 0, row < numberOfRows else { return frame }
        let disclosure = frameOfOutlineCell(atRow: row)
        let end = disclosure.isEmpty ? bounds.maxX - SidebarLayout.leading : disclosure.minX - 2
        frame.origin.x = SidebarLayout.leading + CGFloat(level(forRow: row)) * indentationPerLevel
        frame.size.width = max(0, end - frame.minX)
        // An organization owns the space above it, even if its predecessor is collapsed.
        frame.origin.y = frame.maxY - rowHeight
        frame.size.height = rowHeight
        return frame
    }

    func follow(_ clip: NSClipView) {
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateViewport),
                                               name: NSView.boundsDidChangeNotification, object: clip)
    }

    // Horizontal scrolling changes the viewport without asking existing rows for new frames.
    @objc private func updateViewport() {
        guard lastRightEdge != rightEdge else { return }
        lastRightEdge = rightEdge
        enumerateAvailableRowViews { row, index in
            let key = NSOutlineView.disclosureButtonIdentifier
            guard let button = row.subviews.first(where: { $0.identifier == key }),
                  let cell = row.view(atColumn: 0) as? SidebarCell else { return }
            button.frame = row.convert(self.frameOfOutlineCell(atRow: index), from: self)
            cell.frame = row.convert(self.frameOfCell(atColumn: 0, row: index), from: self)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        if !rows.isEmpty { addCursorRect(rows, cursor: .pointingHand) }
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            sidebar?.activate(row: selectedRow, openFile: true)
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        return sidebar?.contextMenu(row: index)
    }
}
