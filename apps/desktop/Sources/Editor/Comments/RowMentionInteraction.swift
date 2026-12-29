import AppKit

extension OutlineEditor {
    // A prompt can close before a thread exists. Its name is still ordinary editable,
    // synced text. A click can open the composer, never submit an instruction.
    private func agentTags(on line: Line, _ visit: (CommentMention, NSRange) -> Void) {
        let row = outline.rows[line.row]
        guard row.style != .code, row.text.utf8.count <= CommentAnchor.maxBytes,
              row.text.utf8.contains(0x40) else { return }
        for agent in rowRequests.uniqueAgents {
            for match in agent.matches(in: row.text) {
                guard !row.runs.contains(where: {
                    ($0.style.href != nil || $0.style.marks & InlineStyle.code != 0)
                        && NSIntersectionRange(match, $0.range).length > 0
                }) else { continue }
                visit(agent, match)
            }
        }
    }

    func drawAgentTags(in dirty: NSRect) {
        guard !rowRequests.uniqueAgents.isEmpty, !restoringTree, composition.pending == nil,
              !hasMarkedText(), !rowRequests.isOpen else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor.controlAccentColor.withAlphaComponent(0.09).setFill()
        for row in visibleRows() where row.bottom > dirty.minY && row.top < dirty.maxY {
            let line = lines[row.index]
            agentTags(on: line) { _, tag in
                let range = NSRange(location: line.start + tag.location, length: tag.length)
                enumerateCommentRects(for: range) { rect in
                    if dirty.intersects(rect) {
                        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                    }
                    return true
                }
            }
        }
    }

    func openAgentTag(at point: NSPoint) {
        guard let workspace, !rowRequests.uniqueAgents.isEmpty, !rowRequests.isOpen,
              canFollow, canEditVisibleRows, !hasMarkedText(), composition.pending == nil else { return }
        let index = characterIndexForInsertion(at: point)
        let line = lines[line(at: index)]
        let row = outline.rows[line.row]
        guard let id = workspace.ids[row.id] else { return }
        var hits = [(CommentMention, NSRange)]()
        agentTags(on: line) { agent, tag in
            let range = NSRange(location: line.start + tag.location, length: tag.length)
            guard (range.location...NSMaxRange(range)).contains(index) else { return }
            enumerateCommentRects(for: range) { rect in
                guard rect.contains(point) else { return true }
                hits.append((agent, tag))
                return false
            }
        }
        guard hits.count == 1, let (agent, tag) = hits.first, rowRequests.canPick?(agent) == true,
              let anchor = agent.rowAnchor(rowID: id, text: workspace.commentText(row), range: tag) else { return }
        rowRequests.onPick?(anchor, agent)
    }
}
