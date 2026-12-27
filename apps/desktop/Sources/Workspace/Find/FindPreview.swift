import AppKit

/// A preview may unfold ancestors but never moves the editing cursor. Restore
/// the viewport on cancellation only while this editor is still unchanged.
@MainActor
final class FindPreview {
    weak var editor: OutlineEditor?
    private let focus: UInt64?
    private let origin: NSPoint
    private let visibility: OutlineEditor.BranchVisibility

    init(_ editor: OutlineEditor) {
        self.editor = editor
        focus = editor.focusID
        origin = editor.visibleRect.origin
        visibility = editor.visibility
    }

    func restore() {
        guard let editor, editor.canFollow else { return }
        if focus != editor.focusID || visibility.folded != editor.visibility.folded {
            let selection = editor.selection()
            editor.visibility = visibility
            editor.present(editor.outline, at: selection, scrollToCaret: false, reuse: .matching)
        }
        editor.scroll(origin)
    }
}

extension WorkspaceWindow {
    func clearFindHighlight() {
        finding.preview = nil
        editor?.findRanges = []
        commentUI.clearFindHit()
    }

    func previewFindHit(_ hit: FindHit?) {
        if let previous = finding.preview, previous.editor === editor { previous.restore() }
        clearFindHighlight()
        guard let hit, hit.item.id.workspaceID == (remoteID ?? store.id),
              hit.item.id.documentID == currentID, let editor, editor.canFollow else { return }
        switch hit.item.id.target {
        case .comment:
            guard let thread = try? matchingComment(hit),
                  let target = editor.commentHighlights.target(for: thread.anchor, in: editor) else { return }
            finding.preview = FindPreview(editor)
            editor.revealPeer(at: target.row, offset: target.range.location, center: true)
            guard let line = editor.lines.index(ofRow: target.row),
                  let start = editor.presencePosition(line: line, offset: target.range.location) else { return }
            editor.findRanges = [NSRange(location: start, length: target.range.length)]
        case .row, .attachment:
            finding.preview = FindPreview(editor)
            _ = showRowMatch(hit, commit: false)
        }
    }

    /// Reconstruct the text at its original row and UTF-16 offset. Never reuse a
    /// stale range after a remote edit or reveal another occurrence by accident.
    func showRowMatch(_ hit: FindHit, commit: Bool) -> Bool {
        let id: String
        let offset: Int
        let attachment: Bool
        switch hit.item.id.target {
        case .row(let row, let start): (id, offset, attachment) = (row, start, false)
        case .attachment(let row, let start, _): (id, offset, attachment) = (row, start, true)
        case .comment: return false
        }
        guard let editor, editor.canFollow, let workspace = editor.workspace,
              let index = editor.outline.rows.firstIndex(where: { workspace.ids[$0.id] == id }),
              let row = try? workspace.export.row(editor.outline.rows[index])
        else { return false }
        var current = FindSnapshot()
        current.append(row, in: hit.item.id.workspaceID, document: hit.item.id.documentID, path: hit.item.path)
        guard current.items.contains(where: { $0.id == hit.item.id && $0.text.utf8.elementsEqual(hit.item.text.utf8) })
        else { return false }
        let ranges = attachment ? [NSRange(location: 0, length: 1)] : hit.ranges
        let start = offset + (ranges.first?.location ?? 0)
        editor.revealPeer(at: index, offset: start, center: true)
        guard let line = editor.lines.index(ofRow: index) else { return false }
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
    func drawFindMatches(in dirty: NSRect) {
        guard !findRanges.isEmpty, let manager = textLayoutManager else { return }
        NSColor.systemYellow.withAlphaComponent(0.52).setFill()
        for match in findRanges {
            guard NSMaxRange(match) <= (textStorage?.length ?? 0),
                  let start = manager.location(manager.documentRange.location, offsetBy: match.location),
                  let end = manager.location(start, offsetBy: match.length),
                  let range = NSTextRange(location: start, end: end) else { continue }
            manager.enumerateTextSegments(in: range, type: .selection, options: .rangeNotRequired) { _, rect, _, _ in
                let box = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
                if box.intersects(dirty) { box.fill() }
                return box.minY <= dirty.maxY
            }
        }
    }
}
