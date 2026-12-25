import AppKit

extension OutlineEditor {
    // A paragraph can wrap, and the last one can own a second, empty row.
    func rows(in fragment: OutlineFragment) -> [RowLayout] {
        guard let manager = textLayoutManager, fragment.textElement != nil else { return [] }
        let parts = fragment.textLineFragments
        guard let first = parts.first, let last = parts.last else { return [] }
        let inset = textContainerOrigin
        let frame = fragment.layoutFragmentFrame
        let origin = CGPoint(x: frame.minX + inset.x, y: frame.minY + inset.y)
        let base = outline.rows[lines[0].row].depth
        let offset = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
        let index = displayLine(at: offset)
        func row(_ i: Int, _ a: NSTextLineFragment, _ b: NSTextLineFragment, extra: Bool = false) -> RowLayout {
            let row = lines[i].row
            let item = outline.rows[row]
            var start = a.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
            var end = b.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
            if extra {
                start.origin.x = inset.x + (textContainer?.lineFragmentPadding ?? 0) + indent(for: item.depth - base)
                end = start
            }
            let controls = lines[i].controls
            var backArrowCenter: CGPoint?
            // Multiline marked text can map several paragraphs to the focused row.
            if controls.focused && offset == 0 {
                let baseline = start.minY + a.glyphOrigin.y
                // The arrowhead puts more ink above the diagonal's midpoint.
                let y = baseline - rowFont.capHeight / 2 + 0.5
                backArrowCenter = CGPoint(x: start.maxX + 13, y: y)
            }
            return RowLayout(index: i, id: item.id, depth: item.depth - base,
                first: start, last: end, origin: origin, fragment: extra ? nil : fragment,
                controls: controls, backArrowCenter: backArrowCenter)
        }
        guard parts.count > 1, last.characterRange.length == 0 else { return [row(index, first, last)] }
        let primary = row(index, first, parts[parts.count - 2])
        let tail = displayLine(at: textStorage?.length ?? offset)
        return tail > index ? [primary, row(tail, last, last, extra: true)] : [primary]
    }

    func visibleRows(padding: CGFloat = 0) -> [RowLayout] {
        guard let manager = textLayoutManager,
              let visible = manager.textViewportLayoutController.viewportRange else { return [] }
        var result: [RowLayout] = []
        var start = visible.location
        if padding > 0 {
            // Capture adjacent rows only if already laid out. Forcing layout above the
            // viewport can move the visible fragments away from their hit-test positions.
            let i = displayLine(at: manager.offset(from: manager.documentRange.location, to: start))
            if i > 0, let previous = manager.location(manager.documentRange.location, offsetBy: lines[i - 1].start) {
                start = previous
            }
        }
        let bottom = visibleRect.maxY + padding - textContainerOrigin.y
        manager.enumerateTextLayoutFragments(from: start, options: .ensuresExtraLineFragment) { fragment in
            guard fragment.layoutFragmentFrame.minY < bottom, let fragment = fragment as? OutlineFragment else { return false }
            result.append(contentsOf: self.rows(in: fragment))
            return true
        }
        return result
    }

    override var shouldDrawInsertionPoint: Bool { !isOutlineMode && super.shouldDrawInsertionPoint }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if let hoveredRow, let grip = hoveredRow.gripRect, rect.intersects(grip) { hoveredRow.drawHover() }
        guard isOutlineMode, !restoringTree else { return }
        let groups = selectedLineGroups
        for row in visibleRows() where groups.contains(where: { $0.contains(row.index) }) {
            drawRowSelection(row, in: rect)
        }
    }

    var textRight: CGFloat {
        bounds.width - textContainerOrigin.x - (textContainer?.lineFragmentPadding ?? 0)
    }

    func drawRowSelection(_ row: RowLayout, in rect: NSRect) {
        NSColor.systemGreen.withAlphaComponent(0.32).setFill()
        NSRect(x: row.first.minX, y: row.top, width: max(0, textRight - row.first.minX),
               height: row.bottom - row.top).intersection(rect).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if !isOutlineMode, focusID == nil, textStorage?.length == 0 && outline.rows.count == 1 {
            let hint = "새 줄은 Return, 들여쓰기는 Tab"
            hint.draw(at: NSPoint(x: textContainerOrigin.x + 34, y: textContainerOrigin.y),
                      withAttributes: [.font: rowFont, .foregroundColor: NSColor.placeholderTextColor])
        }
    }
}
