import AppKit

// NSTextView paints the native selection in a child view. A transparent, noninteractive
// sibling keeps remote carets visible above it without allocating a document-sized layer.
final class PeerOverlay: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh(in editor: OutlineEditor) {
        if superview == nil {
            setAccessibilityElement(false)
            editor.addSubview(self, positioned: .above, relativeTo: nil)
            if let clip = editor.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(updateViewport),
                                                       name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        updateViewport()
    }

    @objc private func updateViewport() {
        guard let editor = superview else { return }
        let viewport = editor.visibleRect
        if frame != viewport {
            frame = viewport
            bounds = viewport
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        (superview as? OutlineEditor)?.drawPeerOverlays()
    }
}

extension OutlineEditor {
    private struct PeerLabels {
        let line: NSRect
        let caret: NSRect?
        let left: CGFloat
        var peers: [PresencePeer] = []
    }

    // Composite overlapping selections together so the background never obscures the text.
    func drawPeerSelections(in rect: NSRect) {
        guard let presence, !restoringTree, composition.depth == 0, !presence.peers.isEmpty,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let selected = presence.peers.filter { $0.location.hasSelection }
        let area = rect.intersection(visibleRect)
        guard !selected.isEmpty, !area.isEmpty else { return }
        let rows = visibleRows().filter { $0.bottom > area.minY && $0.top < area.maxY }
        let opacity: CGFloat = selected.count > 1 ? 0.46 : 1
        if selected.count > 1 {
            context.saveGState()
            context.setAlpha(opacity)
            context.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
        }
        for peer in selected {
            let location = peer.location
            guard let first = presence.rowIndex(location.rowID), let last = presence.rowIndex(location.endRowID),
                  first <= last else { continue }
            let alpha: CGFloat = location.activity == .idle ? 0.11 : 0.23
            let color = presence.color(for: peer.clientID).withAlphaComponent(alpha / opacity)
            for row in rows where (first...last).contains(lines[row.index].row) {
                drawSelection(location, in: row, first: first, last: last, color: color)
            }
        }
        if selected.count > 1 {
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    fileprivate func drawPeerOverlays() {
        guard let presence, !presence.peers.isEmpty, !restoringTree,
              composition.depth == 0 else { return }
        let rows = visibleRows()
        guard !rows.isEmpty else { return }
        let visible = Set(rows.map(\.index))
        var tags = [CGFloat: PeerLabels]()
        var carets = [Int: (rect: NSRect, count: Int)]()
        var pointers = Set<Int>()
        for peer in presence.peers {
            let location = peer.location
            let color = presence.color(for: peer.clientID)
            let last = presence.rowIndex(location.endRowID)
            var anchor: NSRect?
            if let last, !location.outline, let line = lines.index(ofRow: last), visible.contains(line),
               let position = presencePosition(line: line, offset: location.endOffset),
               let caret = carets[position]?.rect ?? presenceCaret(at: position) {
                let count = carets[position]?.count ?? 0
                if count < 4 {
                    let rect = peerCaret(caret, at: position, stacked: count)
                    drawPeerCaret(rect, color: color, quiet: location.activity == .idle)
                    carets[position] = (caret, count + 1)
                }
                if location.viewport == nil { anchor = caret }
            }
            if let target = location.viewport.flatMap(presence.rowIndex) ?? last,
               let index = peerLabelLine(for: target), let row = rows.first(where: { $0.index == index }) {
                let line = row.presenceLine(at: anchor)
                let left = max(line.maxX, row.backButton?.maxX ?? 0) + 7
                let group = PeerLabels(line: line, caret: anchor, left: left)
                tags[line.midY, default: group].peers.append(peer)
            }
            if location.activity != .idle, let pointer = location.pointerRowID, let offset = location.pointerOffset,
               let index = presence.rowIndex(pointer), let line = lines.index(ofRow: index),
               visible.contains(line), let position = presencePosition(line: line, offset: offset),
               pointers.insert(position).inserted, let rect = presenceCaret(at: position) {
                drawPeerPointer(rect, color: color)
            }
        }
        var occupied = [NSRect]()
        for group in tags.values.sorted(by: { $0.line.midY < $1.line.midY }) {
            drawTags(group, presence: presence, rows: rows, occupied: &occupied)
        }
    }

    // Show a collaborator inside a collapsed branch on the folded parent without changing the fold.
    private func peerLabelLine(for row: Int) -> Int? {
        if let index = lines.index(ofRow: row) { return index }
        guard let previous = lines.previousRow(before: row), let index = lines.index(ofRow: previous),
              lines[index].controls.collapsed, branch(previous).contains(row) else { return nil }
        return index
    }

    private func drawSelection(_ location: PresenceLocation, in row: RowLayout,
                               first: Int, last: Int, color: NSColor) {
        color.setFill()
        if location.outline {
            NSRect(x: row.contentLeft, y: row.top, width: max(0, textRight - row.contentLeft),
                   height: row.bottom - row.top).fill()
            return
        }
        guard first != last || location.offset < location.endOffset, let manager = textLayoutManager else { return }
        let current = lines[row.index].row
        let from = first == current ? location.offset : 0
        let to = last == current ? location.endOffset : outline.rows[current].text.utf16.count
        guard let start = presencePosition(line: row.index, offset: from),
              let end = presencePosition(line: row.index, offset: to), end > start,
              let lower = manager.location(manager.documentRange.location, offsetBy: start),
              let upper = manager.location(manager.documentRange.location, offsetBy: end),
              let range = NSTextRange(location: lower, end: upper) else { return }
        manager.enumerateTextSegments(in: range, type: .selection, options: .rangeNotRequired) { _, rect, _, _ in
            let visible = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
            if visible.minY > self.visibleRect.maxY { return false }
            if visible.maxY >= self.visibleRect.minY { visible.fill() }
            return true
        }
    }

    private func drawPeerCaret(_ rect: NSRect, color: NSColor, quiet: Bool) {
        color.withAlphaComponent(quiet ? 0.6 : 1).setFill()
        NSRect(x: rect.minX - 1, y: rect.minY, width: 2, height: rect.height).fill()
        let cap = NSBezierPath(ovalIn: NSRect(x: rect.minX - 2.5, y: rect.minY - 2, width: 5, height: 5))
        NSColor.textBackgroundColor.setStroke()
        cap.stroke()
        cap.fill()
    }

    private func drawPeerPointer(_ rect: NSRect, color: NSColor) {
        let x = rect.minX, y = rect.maxY - 2
        let pointer = NSBezierPath()
        pointer.move(to: NSPoint(x: x, y: y))
        pointer.line(to: NSPoint(x: x + 4, y: y + 14))
        pointer.line(to: NSPoint(x: x + 7, y: y + 8))
        pointer.line(to: NSPoint(x: x + 14, y: y + 6))
        pointer.close()
        pointer.lineJoinStyle = .round
        pointer.lineWidth = 2
        NSColor.textBackgroundColor.setStroke()
        pointer.stroke()
        color.setFill()
        pointer.fill()
    }

    private func drawTags(_ group: PeerLabels, presence: WorkspacePresence, rows: [RowLayout], occupied: inout [NSRect]) {
        let peers = group.peers
        if peers.count == 1, let peer = peers.first, let caret = group.caret {
            let activity = peer.location.activity
            let title = presence.name(for: peer) + " · " + activity.title
            if let frame = peerLabel(above: caret, width: Self.tagWidth(title), rows: rows, occupied: occupied) {
                drawTag(title, in: frame, color: presence.color(for: peer.clientID), activity: activity)
                occupied.append(frame)
                return
            }
        }
        var left = group.left
        let right = visibleRect.maxX - 8
        let width = right - left
        guard width >= 18 else {
            let badge = NSRect(x: 2, y: group.line.midY - 9.5, width: 18, height: 19)
            if peers.count == 1, let peer = peers.first, !rows.contains(where: { $0.gripRect?.intersects(badge) == true }) {
                drawTag(peer.person.initial, in: badge, color: presence.color(for: peer.clientID),
                        activity: peer.location.activity)
                occupied.append(badge)
                return
            }
            for (i, peer) in peers.prefix(2).enumerated() {
                presence.color(for: peer.clientID).setFill()
                NSRect(x: 3 + 4 * CGFloat(i), y: group.line.midY - 8, width: 3, height: 16).fill()
            }
            return
        }
        let count = min(peers.count, 4, Int((width + 4) / 22))
        for (i, peer) in peers.prefix(count).enumerated() {
            let activity = peer.location.activity
            let label = presence.name(for: peer)
            var remaining = peers.count - i
            let title: String
            let space = right - left - CGFloat(count - i - 1) * 22
            if i == count - 1 && remaining > 1 {
                title = "+\(remaining)"
            } else {
                remaining = 1
                let full = label + " · " + activity.title
                title = [full, label].first { Self.tagWidth($0) <= space } ?? peer.person.initial
            }
            let size = min(Self.tagWidth(title), space)
            let rect = NSRect(x: left, y: group.line.midY - 9.5, width: size, height: 19)
            let color = remaining == 1 ? presence.color(for: peer.clientID) : NSColor.secondaryLabelColor
            drawTag(title, in: rect, color: color, activity: remaining == 1 ? activity : .viewing)
            occupied.append(rect)
            left = rect.maxX + 4
        }
    }

    private func drawTag(_ title: String, in rect: NSRect, color: NSColor, activity: PresenceActivity) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        color.withAlphaComponent(activity == .editing ? 1 : 0.13).setFill()
        shape.fill()
        color.withAlphaComponent(activity == .idle ? 0.45 : 0.85).setStroke()
        shape.stroke()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let ink: NSColor = activity == .editing ? .white : activity == .idle ? .secondaryLabelColor : .labelColor
        title.draw(in: rect.insetBy(dx: 2, dy: 2.5), withAttributes: [.font: Self.tagFont, .foregroundColor: ink,
                                                                    .paragraphStyle: style])
    }

    private static let tagFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    private static func tagWidth(_ title: String) -> CGFloat {
        max(18, ceil(title.size(withAttributes: [.font: tagFont]).width) + 12)
    }
}
