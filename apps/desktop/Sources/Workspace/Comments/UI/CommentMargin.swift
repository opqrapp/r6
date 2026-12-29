import AppKit

/// Read-only previews share the available margin with a single active popup.
/// Keep split panes and the document panel free of duplicate discussions.
@MainActor
final class CommentMargin: NSObject {
    private unowned let owner: WorkspaceWindow
    private weak var editor: OutlineEditor?
    private var threads = [String: CommentThread]()
    private var previews = [String: CommentMarginPreview]()
    private var pending = false

    init(owner: WorkspaceWindow) {
        self.owner = owner
    }

    isolated deinit { clear() }

    func update(_ all: [CommentThread]) {
        var here = [String: CommentThread]()
        if let document = owner.currentID {
            for thread in all where thread.documentID == document && !thread.resolved && !thread.deleted {
                // The assignee is already visible in the outline. Only surface a failed delivery twice.
                if thread.assigneeID != nil, thread.anchor.rowMention != nil, thread.delivery != .failed { continue }
                guard owner.paneLayout.groups.count == 1 || thread.assigneeID != nil else { continue }
                here[thread.id] = thread
            }
        }
        let next = here.isEmpty ? nil : owner.editor
        if editor !== next {
            clear()
            editor = next
            // TextKit finishes wrapping and composing text after storage notifications.
            next?.commentHighlights.onViewportDraw = { [weak self] in self?.schedule() }
            if next != nil {
                NotificationCenter.default.addObserver(self, selector: #selector(schedule),
                                                       name: NSView.frameDidChangeNotification,
                                                       object: owner.commentUI.panel)
            }
            if let clip = next?.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(schedule), name: name, object: clip)
                }
            }
        }
        for (id, preview) in previews where here[id] != threads[id] {
            preview.removeFromSuperview()
            previews[id] = nil
        }
        threads = here
        if next != nil { schedule() }
    }

    private func clear() {
        NotificationCenter.default.removeObserver(self)
        editor?.commentHighlights.onViewportDraw = nil
        for preview in previews.values { preview.removeFromSuperview() }
        previews.removeAll()
    }

    @objc private func schedule() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pending = false
            place()
        }
    }

    private func place() {
        var visible = [String: CommentMarginPreview]()
        defer {
            for (id, preview) in previews where visible[id] == nil { preview.removeFromSuperview() }
            previews = visible
        }
        guard let editor, editor === owner.editor, editor.window === owner.window, !editor.isHiddenOrHasHiddenAncestor,
              owner.finding.tabs == nil, owner.finding.preview == nil, editor.canFollow, !editor.isOutlineMode,
              editor.inlinePanel == nil, editor.pageCommand == nil, !editor.rowRequests.isOpen else { return }
        let clip = editor.visibleRect
        let rows = editor.visibleRows().filter { $0.bottom > clip.minY && $0.top < clip.maxY }
        let targets = editor.commentHighlights.visibleMarks(in: editor, rows: rows, limit: 16)
        guard !targets.isEmpty else { return }

        var occupied = editor.commentMarginObstacles(rows: rows)
        let ui = owner.commentUI
        if ui.isPopupOpen {
            let popup = editor.convert(ui.panel.bounds, from: ui.panel)
            occupied.append(popup.insetBy(dx: -8, dy: -8))
        }
        let comments = owner.syncUI.comments
        let builder = CommentRows(userID: comments.userID, members: comments.members(for: owner.currentID))
        var below = clip.minY
        for target in targets {
            guard target.id != ui.screen.threadID, let thread = threads[target.id] else { continue }
            let assignment = thread.assigneeID != nil
            guard assignment || clip.width >= CommentMarginPlacement.minimumViewport else { continue }
            let preview = previews[target.id] ?? CommentMarginPreview(thread: thread, rows: builder)
            let frame: NSRect
            if assignment {
                guard let row = rows.first(where: { $0.top <= target.rect.midY && target.rect.midY < $0.bottom }) else { continue }
                let gap: CGFloat = editor.presence?.peers.isEmpty == false ? 160 : 38
                let origin = NSPoint(x: ceil(max(row.last.maxX, target.rect.maxX) + gap), y: round(row.last.midY - 10))
                frame = NSRect(origin: origin, size: preview.frame.size)
                guard clip.contains(frame), !visible.values.contains(where: { $0.frame.intersects(frame) }) else { continue }
                occupied.append(frame)
            } else {
                guard let card = CommentMarginPlacement.frame(in: clip, mark: target.rect, height: preview.frame.height,
                                                              below: below, occupied: occupied) else { continue }
                frame = card
                below = frame.maxY + 8
            }
            preview.place(in: editor, at: frame, phrase: target.rect)
            visible[target.id] = preview
            if visible.count == 8 { break }
        }
    }
}

extension OutlineEditor {
    // A short first line is not a guarantee of space farther down the card.
    // Wrapped paragraphs and code blocks reserve their entire width. Leave
    // room beyond the final glyph for an end-of-paragraph link button.
    func commentMarginObstacles(rows: [RowLayout]? = nil) -> [NSRect] {
        let clip = visibleRect
        let items = rows ?? visibleRows()
        guard !items.isEmpty else { return [clip] }
        let gap: CGFloat = presence?.peers.isEmpty == false ? 160 : 38
        return items.map { row in
            let full = row.controls.style == .code || row.first.minY != row.last.minY
            let right = full ? clip.maxX : row.first.maxX + gap
            return NSRect(x: clip.minX, y: row.top, width: max(0, right - clip.minX), height: row.bottom - row.top)
        }
    }
}
