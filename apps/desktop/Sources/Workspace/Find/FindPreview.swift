import AppKit

/// A preview may unfold ancestors but never moves the editing cursor. Restore
/// the viewport on cancellation only while this editor is still unchanged.
@MainActor
final class FindPreview {
    weak var editor: OutlineEditor?
    private let focus: UInt64?
    private let selection: OutlineEditor.Selection
    private let origin: NSPoint
    private let visibility: OutlineEditor.BranchVisibility

    init(_ editor: OutlineEditor) {
        self.editor = editor
        focus = editor.focusID
        selection = editor.selection()
        origin = editor.visibleRect.origin
        visibility = editor.visibility
    }

    func restore(scroll: Bool = true) {
        guard let editor, editor.canFollow else { return }
        if focus != editor.focusID || visibility.folded != editor.visibility.folded {
            editor.visibility = visibility
            editor.present(editor.outline, at: selection, scrollToCaret: false, reuse: .matching)
        }
        if scroll { editor.scroll(origin) }
    }
}

extension WorkspaceWindow {
    // A remote edit above a match can change its absolute range without
    // changing its row, text or occurrence. Re-resolve only an active preview.
    func invalidateFindPreview() {
        let selected = finding.preview == nil ? finding.invalidatedPreview : panel.find.list.selected?.id
        clearFindHighlight()
        finding.invalidatedPreview = selected
    }

    func clearFindHighlight(keepPreview: Bool = false) {
        finding.invalidatedPreview = nil
        finding.excerpt?.remove()
        finding.excerpt = nil
        if !keepPreview { finding.preview = nil }
        editor?.findRanges = []
        commentUI.clearFindHit()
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
        window?.contentView?.layoutSubtreeIfNeeded()
        if !commit && finding.preview == nil { finding.preview = FindPreview(editor) }
        switch hit.item.id.target {
        case .comment:
            guard let thread = try syncUI.comments.matchingComment(hit) else { return false }
            if commit {
                commitFindTab()
                commentUI.revealMatch(hit, thread: thread.id)
            } else if let target = editor.commentHighlights.target(for: thread.anchor, in: editor) {
                guard let line = editor.revealLine(at: target.row),
                      let start = editor.presencePosition(line: line, offset: target.range.location) else { return false }
                editor.findRanges = [NSRange(location: start, length: target.range.length)]
            } else if let tab = paneLayout.activeTab {
                finding.excerpt = FindWindowExcerpt(hit: hit, owner: self, source: self, tab: tab.id)
                return finding.excerpt != nil
            }
        case .row, .attachment:
            guard showRowMatch(hit, commit: commit) else { return false }
            if commit { commitFindTab() }
        }
        return true
    }

    private func showRowMatch(_ hit: FindHit, commit: Bool) -> Bool {
        guard let editor, let index = editor.matchingFindRow(hit) else { return false }
        let offset: Int
        let attachment: Bool
        switch hit.item.id.target {
        case .row(_, let start): (offset, attachment) = (start, false)
        case .attachment(_, let start, _): (offset, attachment) = (start, true)
        case .comment: return false
        }
        let ranges = attachment ? [NSRange(location: 0, length: 1)] : hit.ranges
        let start = offset + (ranges.first?.location ?? 0)
        guard let line = editor.revealLine(at: index) else { return false }
        let base = editor.lines[line].start
        if commit {
            editor.isOutlineMode = false
            editor.setSelectedRange(NSRange(location: base + start, length: 0))
        }
        editor.findRanges = ranges.map { NSRange(location: base + offset + $0.location, length: $0.length) }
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
        guard !findRanges.isEmpty, let manager = textLayoutManager else { return }
        NSColor.systemYellow.withAlphaComponent(0.52).setFill()
        for match in findRanges {
            guard let range = findRange(match, in: manager) else { continue }
            enumerateFindRects(range, in: manager) { box in
                if box.intersects(dirty) { box.fill() }
                return box.minY <= dirty.maxY
            }
        }
    }
}
