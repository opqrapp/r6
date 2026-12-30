import AppKit

/// A preview may unfold ancestors but never moves the editing cursor. Restore
/// the viewport on cancellation only while this editor is still unchanged.
@MainActor
final class FindPreview {
    weak var editor: OutlineEditor?
    private let selection: OutlineEditor.Selection
    private let origin: NSPoint
    fileprivate let visibility: OutlineEditor.BranchVisibility

    init(_ editor: OutlineEditor) {
        self.editor = editor
        selection = editor.selection()
        origin = editor.visibleRect.origin
        visibility = editor.visibility
    }

    func restore(scroll: Bool = true) {
        reveal(nil)
        if scroll, let editor, editor.canFollow { editor.scroll(origin) }
    }

    // Always start from the original folds. Moving between siblings inside a
    // folded branch then keeps that branch open without rebuilding the editor.
    func reveal(_ row: Int?) {
        guard let editor, editor.canFollow else { return }
        let focus = editor.focusID
        let folded = editor.visibility.folded
        editor.visibility.restoreBranches(from: visibility)
        if let row, editor.outline.rows.indices.contains(row) {
            let id = editor.outline.rows[row].id
            _ = editor.scope(containing: OutlineEditor.Selection(id, 0))
            editor.reveal(id)
        }
        if focus != editor.focusID || folded != editor.visibility.folded {
            editor.present(editor.outline, at: selection, scrollToCaret: false, reuse: .matching)
        }
    }
}

extension WorkspaceWindow {
    // A remote edit above a match can change its absolute range without
    // changing its row, text or occurrence. Re-resolve only an active preview.
    func invalidateFindPreview() {
        let selected = finding.preview == nil ? finding.invalidatedPreview : panel.find.list.selected?.id
        finding.preview?.restore()
        clearFindHighlight()
        finding.invalidatedPreview = selected
    }

    func clearFindHighlight(keepPreview: Bool = false) {
        finding.invalidatedPreview = nil
        if !keepPreview {
            finding.preview = nil
            editor?.findMatches = nil
        }
        detail.findComment.hide()
        editor?.findRanges = []
        commentUI.clearFindHit()
    }

    // Resolve only the attached editor. This also paints the remaining results
    // when a refresh removes the active occurrence and leaves no selection.
    func highlightFindResults(_ hits: [FindHit]) {
        guard let editor, editor.canFollow, let currentID, editor.findMatches?.hits != hits else { return }
        let document = FindDocumentID(workspaceID: remoteID ?? store.id, documentID: currentID)
        let folds = finding.preview?.visibility.folded ?? editor.visibility.folded
        editor.findMatches = FindMatches(hits, document: document, editor: editor,
                                         folds: folds, threads: space.sync.commentThreads)
    }

    func previewFindHit(_ hit: FindHit?) {
        guard let hit else {
            finding.opening = nil
            finding.preview?.restore()
            clearFindHighlight()
            restoreFindTabs()
            return
        }
        navigateFindHit(hit, commit: false)
    }

    func failFindHit(_ hit: FindHit, message: String = "결과가 바뀌었습니다. 다시 선택하세요.") {
        previewFindHit(nil)
        panel.find.previewFailed(hit, message: message)
    }

    func highlightFindHit(_ hit: FindHit, commit: Bool) throws -> Bool {
        guard let editor, editor.canFollow else { return false }
        if !commit {
            if finding.preview?.editor !== editor {
                window?.contentView?.layoutSubtreeIfNeeded()
                finding.preview = FindPreview(editor)
            }
            let list = panel.find.list
            let selected = panel.isSearching && hit.isSameOccurrence(as: list.selected)
            highlightFindResults(selected ? list.items : [hit])
        }

        let position: FindMatches.Position
        switch hit.item.id.target {
        case .title: return false
        case .comment:
            guard let thread = try syncUI.comments.matchingComment(hit) else { return false }
            if commit {
                commitFindTab()
                commentUI.revealMatch(hit, thread: thread.id)
                return true
            }
            let target = editor.commentHighlights.target(for: thread.anchor.displayAnchor, in: editor)
            detail.findComment.show(hit, anchored: target != nil)
            guard let target else {
                window?.contentView?.layoutSubtreeIfNeeded()
                finding.preview?.restore()
                editor.findRanges = []
                return true
            }
            if target.range.length == 0 {
                editor.findRanges = []
                return true
            }
            position = .init(row: target.row, ranges: [target.range])
        case .row, .attachment:
            if commit {
                guard let index = editor.matchingFindRow(hit) else { return false }
                position = .init(row: index, ranges: hit.rowRanges)
            } else {
                guard let match = editor.findMatches?.positions[hit.id] else { return false }
                position = match
            }
        }

        window?.contentView?.layoutSubtreeIfNeeded()
        if commit {
            editor.showCompletedTarget(at: position.row)
        } else if editor.hiddenCompletedBranch(containing: position.row) != nil {
            editor.findRanges = []
            return true
        } else {
            finding.preview?.reveal(position.row)
        }
        guard let line = editor.revealLine(at: position.row) else { return false }
        let base = editor.lines[line].start
        let ranges = position.ranges.compactMap { $0.findOffset(by: base) }
        guard let first = ranges.first else { return false }
        if commit {
            editor.isOutlineMode = false
            editor.setSelectedRange(NSRange(location: first.location, length: 0))
            commitFindTab()
        }
        editor.findRanges = ranges
        return true
    }
}

extension OutlineEditor {
    private func findRange(_ match: NSRange, in manager: NSTextLayoutManager) -> NSTextRange? {
        guard let storage = textStorage, (0..<storage.length).contains(match.location),
              match.length > 0, match.length <= storage.length - match.location,
              let start = manager.location(manager.documentRange.location, offsetBy: match.location),
              let end = manager.location(start, offsetBy: match.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    // At a soft wrap the insertion point can belong to the preceding line.
    // Measure the same selection segments we paint, including wrapped matches.
    private func enumerateFindRects(_ range: NSTextRange, in manager: NSTextLayoutManager,
                                    _ visit: (NSRect) -> Bool) {
        manager.enumerateTextSegments(in: range, type: .selection, options: .rangeNotRequired) { _, rect, _, _ in
            visit(rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y))
        }
    }

    private func findMatchVisible(in clip: NSRect, manager: NSTextLayoutManager) -> Bool {
        findRanges.allSatisfy { match in
            guard let range = findRange(match, in: manager) else { return false }
            var visible = false
            enumerateFindRects(range, in: manager) { box in
                visible = box.minY >= clip.minY && box.maxY <= clip.maxY
                return visible
            }
            return visible
        }
    }

    func revealFindMatch() {
        guard let match = findRanges.first, let manager = textLayoutManager,
              let range = findRange(match, in: manager), let scrollView = enclosingScrollView else { return }
        let viewport = manager.textViewportLayoutController
        scrollView.layoutSubtreeIfNeeded()
        viewport.layoutViewport()
        // Decide before the first scroll. A distant jump may expose the target
        // at the edge of the viewport while its final position is still settling.
        if viewport.viewportRange?.contains(range.location) == true {
            if findMatchVisible(in: scrollView.contentView.bounds, manager: manager) { return }
        } else {
            scrollRangeToVisible(NSRange(location: match.location, length: 0))
        }
        // A distant jump replaces estimates with measured paragraphs. The scrollbar
        // can then narrow the viewport and wrap them once more.
        for _ in 0..<3 {
            scrollView.layoutSubtreeIfNeeded()
            viewport.layoutViewport()
            manager.ensureLayout(for: range)
            updateScrollHeight()
            var first: NSRect?
            enumerateFindRects(range, in: manager) { box in
                first = box
                return false
            }
            guard let first else { return }
            let clip = scrollView.contentView.bounds
            let y = max(0, first.midY - clip.height / 2)
            if abs(y - clip.minY) <= 1 { return }
            scroll(NSPoint(x: clip.minX, y: y))
        }
        viewport.layoutViewport()
    }

    func drawFindMatches(in dirty: NSRect) {
        guard !restoringTree, !findRanges.isEmpty || findMatches?.positions.isEmpty == false,
              let manager = textLayoutManager, let viewport = manager.textViewportLayoutController.viewportRange
        else { return }
        let dark = AppSettings.nightTheme || effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let current = NSColor.systemYellow.withAlphaComponent(dark ? 0.36 : 0.56)
        let other = NSColor.systemYellow.withAlphaComponent(dark ? 0.16 : 0.24)
        func draw(_ match: NSRange, selected: Bool) {
            guard let range = findRange(match, in: manager),
                  viewport.contains(range.location) || viewport.contains(range.endLocation) ||
                    range.contains(viewport.location) else { return }
            enumerateFindRects(range, in: manager) { box in
                if box.intersects(dirty) {
                    (selected ? current : other).setFill()
                    box.fill()
                    if selected {
                        NSColor.systemOrange.setFill()
                        NSRect(x: box.minX, y: box.maxY - 2, width: box.width, height: 2).fill()
                    }
                }
                return box.minY <= dirty.maxY
            }
        }

        if let matches = findMatches {
            for row in visibleRows() where row.bottom > dirty.minY && row.top < dirty.maxY {
                if row.collapsed, let count = matches.folded[row.id], count > 0 {
                    drawFoldedFindCount(count, on: row)
                }
                let line = lines[row.index]
                guard let ranges = matches.ranges[line.row] else { continue }
                let visible = visibleFindSpan(in: row, dirty: dirty)
                for relative in ranges {
                    if let visible, NSIntersectionRange(visible, relative).length == 0 { continue }
                    guard let match = relative.findOffset(by: line.start), !findRanges.contains(match) else { continue }
                    draw(match, selected: false)
                }
            }
        }
        for match in findRanges { draw(match, selected: true) }
    }

    // A single wrapped paragraph can contain thousands of occurrences. Reject
    // offscreen lines before asking TextKit to measure each selection.
    private func visibleFindSpan(in row: RowLayout, dirty: NSRect) -> NSRange? {
        guard row.first.minY < dirty.minY || row.last.maxY > dirty.maxY,
              let parts = row.fragment?.textLineFragments, parts.count > 1 else { return nil }
        let upper = dirty.minY - row.origin.y - row.bodyRowHeight
        let lower = dirty.maxY - row.origin.y + row.bodyRowHeight
        guard let first = parts.first(where: { $0.typographicBounds.maxY > upper }),
              let last = parts.last(where: { $0.typographicBounds.minY < lower }) else { return nil }
        return NSUnionRange(first.characterRange, last.characterRange)
    }

    private func drawFoldedFindCount(_ count: Int, on row: RowLayout) {
        let label = NSAttributedString(string: String(count), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.padoInk
        ])
        let size = label.size()
        let width = max(18, ceil(size.width) + 8)
        let badge = NSRect(x: row.right + 3, y: floor(row.first.midY - 8), width: width, height: 16)
        NSColor.systemYellow.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 8, yRadius: 8).fill()
        label.draw(at: NSPoint(x: floor(badge.midX - size.width / 2), y: floor(badge.midY - size.height / 2)))
    }
}
