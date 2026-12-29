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
            let controls = lines[i].controls
            if extra {
                start.origin.x = inset.x + (textContainer?.lineFragmentPadding ?? 0)
                    + indent(for: item.depth - base) + controls.markerWidth
                end = start
            }
            return RowLayout(index: i, id: item.id, depth: item.depth - base,
                first: start, last: end, origin: origin, fragment: extra ? nil : fragment,
                controls: controls, language: item.language, right: textRight,
                bodyRowHeight: paragraphFonts.bodyRowHeight)
        }
        guard parts.count > 1, last.characterRange.length == 0 else { return [row(index, first, last)] }
        let tail = displayLine(at: textStorage?.length ?? offset)
        // A final soft break belongs to the code block, even when its last line is empty.
        if tail == index, lines[index].controls.style == .code { return [row(index, first, last)] }
        let primary = row(index, first, parts[parts.count - 2])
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

    func drawControls(for rows: [RowLayout], at point: CGPoint) {
        guard let first = rows.first, let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: point.x - first.origin.x, y: point.y - first.origin.y)
        for row in rows { row.drawControls(showLinks: composition.pending?.line.row != lines[row.index].row) }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if selectionTools?.previewsRows == true, canFollow, !isOutlineMode, selectedRange().length > 0 {
            let group = selectedLines
            NSColor.systemOrange.withAlphaComponent(0.10).setFill()
            for row in visibleRows() where group.contains(row.index) {
                NSRect(x: row.contentLeft, y: row.top, width: max(0, textRight - row.contentLeft),
                       height: row.bottom - row.top).intersection(rect).fill()
            }
        }
        drawAgentTags(in: rect)
        drawFindMatches(in: rect)
        if let range = selectionTools?.linkHighlight, canFollow {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            enumerateCommentRects(for: range) { segment in
                if segment.intersects(rect) { segment.intersection(rect).fill() }
                return segment.minY < rect.maxY
            }
        }
        drawPeerSelections(in: rect)
        commentHighlights.drawUnderlines(in: rect, editor: self)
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
        NSRect(x: row.contentLeft, y: row.top, width: max(0, textRight - row.contentLeft),
               height: row.bottom - row.top).intersection(rect).fill()
    }
}

extension RowLayout {
    func snapshot(in viewport: CGRect, scale: CGFloat, highlight: OutlineEditor? = nil) -> CALayer? {
        let rect = CGRect(x: viewport.minX, y: top, width: viewport.width, height: bottom - top)
            .intersection(viewport)
        guard !rect.isEmpty,
              let context = CGContext(data: nil, width: Int(ceil(rect.width * scale)),
                                      height: Int(ceil(rect.height * scale)), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        highlight?.drawRowSelection(self, in: rect)
        // The fragment may own a second row. Only this sprite's controls belong here.
        drawControls()
        fragment?.drawText(at: origin, in: context, inheritedCompletion: controls.inheritedCompletion)
        NSGraphicsContext.restoreGraphicsState()
        let sprite = CALayer()
        sprite.name = "row.\(id)"
        sprite.frame = rect
        sprite.contentsScale = scale
        sprite.contents = context.makeImage()
        return sprite
    }
}
