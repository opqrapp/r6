import AppKit

struct PresencePoint: Equatable {
    let rowID: String
    let offset: Int
}

extension RowLayout {
    // One outline row can span many visual lines. Label the one containing the remote caret.
    func presenceLine(at caret: NSRect?) -> NSRect {
        guard let caret, let fragment, first.minY != last.minY else { return last }
        let y = caret.midY - origin.y
        guard let line = fragment.textLineFragments.first(where: {
            $0.typographicBounds.minY <= y && y < $0.typographicBounds.maxY
        }) else { return last }
        return line.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
    }
}

extension OutlineEditor {
    var canFollow: Bool {
        !restoringTree && composition.depth == 0 && composition.pending == nil && !hasMarkedText()
            && rowDrag == nil && imageResize == nil
    }

    func location(clientID: String, documentID: String, activity: PresenceActivity,
                  pointer: PresencePoint?) -> PresenceLocation? {
        guard let workspace, !restoringTree, composition.depth == 0 else { return nil }
        let selected = composition.pending?.before ?? selection()
        guard let first = workspace.ids[selected.first], let last = workspace.ids[selected.last] else { return nil }
        let rows = visibleRows()
        let visible = visibleRect
        let current = rows.first { $0.id == selected.last }
        var viewport: String?
        if current.map({ $0.bottom > visible.minY && $0.top < visible.maxY }) != true,
           let center = rows.first(where: { $0.bottom >= visible.midY }) ?? rows.last {
            viewport = workspace.ids[center.id]
        }
        let result = PresenceLocation(clientID: clientID, documentID: documentID,
                                      rowID: first, offset: selected.start,
                                      endRowID: last, endOffset: selected.end, outline: selected.outline,
                                      viewport: viewport, activity: activity,
                                      pointerRowID: pointer?.rowID, pointerOffset: pointer?.offset)
        return result.valid ? result : nil
    }

    func presencePointer() -> PresencePoint? {
        guard let window, composition.pending == nil else { return nil }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point), let row = visibleRows().first(where: {
            $0.top <= point.y && point.y <= $0.bottom
        }), let id = workspace?.ids[row.id] else { return nil }
        let position = characterIndexForInsertion(at: point)
        let line = lines[row.index]
        let width = outline.rows[line.row].text.utf16.count
        guard position != NSNotFound else { return nil }
        return PresencePoint(rowID: id, offset: min(width, max(position, line.start) - line.start))
    }

    // Peer updates can lead or trail local edits. Never ask TextKit to split an extended grapheme.
    func presencePosition(line index: Int, offset: Int) -> Int? {
        guard lines.indices.contains(index), let storage = textStorage else { return nil }
        let line = lines[index]
        let unit = outline.rows[line.row].collaborationColumn(max(0, offset))
        let (committed, overflow) = line.start.addingReportingOverflow(unit)
        guard !overflow else { return nil }
        var position = committed
        // Remote columns refer to the committed text. Keep points in the replaced span at its
        // leading edge and count back from the unchanged suffix for points after the mark.
        if let pending = composition.pending, committed > pending.affected.location {
            guard let last = lines.last else { return nil }
            let length = last.start + outline.rows[last.row].text.utf16.count
            if committed < NSMaxRange(pending.affected) {
                position = pending.affected.location
            } else {
                position = storage.length - (length - committed)
            }
        }
        guard (0...storage.length).contains(position) else { return nil }
        if composition.pending != nil, position < storage.length {
            position = storage.mutableString.rangeOfComposedCharacterSequence(at: position).location
        }
        return position
    }

    func presenceCaret(at position: Int, affinity: NSSelectionAffinity = .downstream) -> NSRect? {
        guard let manager = textLayoutManager, let storage = textStorage, (0...storage.length).contains(position),
              let anchor = manager.location(manager.documentRange.location, offsetBy: position) else { return nil }
        var result: NSRect?
        var options: NSTextLayoutManager.SegmentOptions = .rangeNotRequired
        if affinity == .upstream { options.insert(.upstreamAffinity) }
        manager.enumerateTextSegments(in: NSTextRange(location: anchor), type: .selection,
                                      options: options) { _, rect, _, _ in
            var caret = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
            caret.size.width = max(1, caret.width)
            result = caret
            return false
        }
        return result
    }

    // The local insertion indicator is a separate AppKit subview drawn over the text. Reserve
    // its center and place simultaneous carets alternately on either side of the same boundary.
    func peerCaret(_ rect: NSRect, at position: Int, stacked: Int) -> NSRect {
        assert((0..<4).contains(stacked))
        let local = !isOutlineMode && selectedRange() == NSRange(location: position, length: 0)
        let slot = stacked + (local ? 1 : 0)
        let shift = CGFloat((slot + 1) / 2) * (slot.isMultiple(of: 2) ? -2.5 : 2.5)
        return rect.offsetBy(dx: shift, dy: 0)
    }

    // Only float a name next to a caret if it won't cover text, controls or another name.
    func peerLabel(above caret: NSRect, width: CGFloat, rows: [RowLayout], occupied: [NSRect]) -> NSRect? {
        let x = min(caret.minX - 1, visibleRect.maxX - width - 16)
        let label = NSRect(x: x, y: caret.minY - 22, width: width, height: 19)
        let padded = label.insetBy(dx: -4, dy: -1)
        guard visibleRect.contains(padded), !occupied.contains(where: { $0.intersects(padded) }) else { return nil }
        for row in rows where row.top < padded.maxY && row.bottom > padded.minY {
            if row.controls.style == .code { return nil }
            guard row.first.minY < padded.maxY, row.last.maxY > padded.minY else { continue }
            if row.last.minY > padded.minY || row.last.maxX > padded.minX { return nil }
        }
        return label
    }

    // Opening a branch changes line indices. Resolve the new line before measuring a target.
    func revealLine(at row: Int) -> Int? {
        guard canFollow, outline.rows.indices.contains(row),
              !hidesCompletedRows || completedBranch(containing: row) == nil else { return nil }
        let id = outline.rows[row].id
        if visibleIndex(ofID: id) == nil {
            let local = selection()
            _ = scope(containing: Selection(id, 0))
            reveal(id)
            present(outline, at: local, scrollToCaret: false, reuse: .matching)
        }
        return visibleIndex(ofID: id)
    }

    // Following changes only the viewport. Keep the local insertion point and undo history intact.
    func revealPeer(at row: Int, offset: Int, center: Bool) {
        guard let index = revealLine(at: row), let target = presencePosition(line: index, offset: offset) else { return }
        scrollRangeToVisible(NSRange(location: target, length: 0))
        guard center else { return }
        layoutSubtreeIfNeeded()
        centerPresence(at: target)
    }

    func centerPresence(at position: Int) {
        // Both a jump and a narrower viewport can expose paragraphs with estimated heights.
        scrollToCenter(at: position)
        textLayoutManager?.textViewportLayoutController.layoutViewport()
        scrollToCenter(at: position)
    }

    private func scrollToCenter(at position: Int) {
        guard let caret = presenceCaret(at: position), abs(caret.midY - visibleRect.midY) > 1 else { return }
        scroll(NSPoint(x: visibleRect.minX, y: max(0, caret.midY - visibleRect.height / 2)))
    }
}
