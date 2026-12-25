import AppKit

final class SidebarTree: NSOutlineView {
    static let disclosureInset: CGFloat = 23

    weak var sidebar: WorkspaceSidebar?
    private var lastRightEdge: CGFloat = 0
    private var rightEdge: CGFloat { enclosingScrollView?.contentView.bounds.maxX ?? visibleRect.maxX }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        guard row >= 0, row < numberOfRows else { return .zero }
        var frame = super.frameOfOutlineCell(atRow: row)
        guard !frame.isEmpty else { return frame }
        frame.origin.x = rightEdge - Self.disclosureInset - frame.width / 2
        return frame
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, row >= 0, row < numberOfRows else { return frame }
        let disclosure = frameOfOutlineCell(atRow: row)
        let end = disclosure.isEmpty ? frame.maxX : disclosure.minX - 2
        frame.origin.x = 16 + CGFloat(level(forRow: row)) * indentationPerLevel
        frame.size.width = max(0, end - frame.minX)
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
