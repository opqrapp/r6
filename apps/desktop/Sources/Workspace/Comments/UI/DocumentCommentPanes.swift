import AppKit

/// The active pane shares its composer with the popover. Other visible panes
/// keep interactive lists, never a second copy of an unsent reply.
@MainActor
final class DocumentCommentPanes {
    private unowned let owner: WorkspaceWindow
    private var expanded = [UUID: Reading]()
    private var previews = [UUID: InactiveComments]()

    struct Reading {
        let document: String
        var thread: String?
        var newAnchor: CommentAnchor?
        var inboxMessage: String?
        var limit = 40
        var position: CGFloat = 0
        var resolved = false
    }

    init(owner: WorkspaceWindow) {
        self.owner = owner
    }

    var current: Reading? {
        guard let pane = owner.paneLayout.activePane, let value = expanded[pane],
              value.document == owner.currentID else { return nil }
        return value
    }

    func remember(_ pane: UUID?, panel: CommentPanel, screen: CommentScreen) {
        guard let pane, !panel.isHidden, !panel.isPopup else { return }
        expanded[pane]?.thread = screen.threadID
        if case .new(let anchor) = screen { expanded[pane]?.newAnchor = anchor }
        else { expanded[pane]?.newAnchor = nil }
        expanded[pane]?.inboxMessage = panel.inboxMessage
        expanded[pane]?.limit = panel.limit
        expanded[pane]?.position = panel.readingPosition
        expanded[pane]?.resolved = panel.showsResolved
    }

    func close(_ pane: UUID?) {
        guard let pane else { return }
        expanded[pane] = nil
        previews.removeValue(forKey: pane)?.panel.removeFromSuperview()
    }

    func reset() {
        for pane in Array(expanded.keys) { close(pane) }
    }

    func expand() {
        guard current == nil, let pane = owner.paneLayout.activePane, let document = owner.currentID else { return }
        expanded[pane] = Reading(document: document)
    }

    func update(_ threads: [CommentThread], panel: CommentPanel, active: UUID?, screen: CommentScreen) {
        let visible = Set(owner.paneLayout.activeTab?.panes ?? [])
        let selected = owner.paneLayout.activePane
        for (id, saved) in expanded where owner.paneView.tiles[id] == nil ||
                owner.panes.contents[id]?.session.id != saved.document {
            close(id)
        }
        for (id, preview) in previews where !visible.contains(id) || id == selected {
            expanded[id]?.resolved = preview.panel.showsResolved
            if expanded[id]?.thread == nil && expanded[id]?.newAnchor == nil {
                expanded[id]?.limit = preview.panel.limit
                expanded[id]?.position = preview.panel.readingPosition
            }
            preview.panel.removeFromSuperview()
            previews[id] = nil
        }
        for id in visible {
            guard let tile = owner.paneView.tiles[id], let content = owner.panes.contents[id] else { continue }
            let document = content.session.id
            let here = threads.filter { $0.documentID == document }
            var anchors = [String: CommentAnchor]()
            for thread in here where !thread.resolved && !thread.deleted { anchors[thread.id] = thread.anchor }
            tile.showComments(count: anchors.count, expanded: expanded[id] != nil)
            let focused = id == selected && id == active
            if focused, case .new(let anchor) = screen { anchors["draft"] = anchor }
            content.editor.setCommentHighlights(anchors, active: focused ? screen.threadID ?? "draft" : nil)
            guard let reading = expanded[id] else { continue }
            let host = tile.commentHost
            if id == selected {
                if focused && !panel.isPopup { attach(panel, to: host) }
            } else {
                let prior = previews[id]
                let resolved = id == active ? panel.showsResolved : reading.resolved
                let preview = prior ?? InactiveComments(owner: owner, pane: id, resolved: resolved)
                previews[id] = preview
                let leavingList = id == active && screen == .list
                if prior == nil { preview.panel.startAtTop(limit: leavingList ? panel.limit : reading.limit) }
                attach(preview.panel, to: host)
                preview.show(here)
                if prior == nil, leavingList || (reading.thread == nil && reading.newAnchor == nil) {
                    preview.panel.restorePosition(leavingList ? panel.readingPosition : reading.position)
                }
            }
        }
    }

    private func attach(_ panel: CommentPanel, to host: NSView) {
        if panel.superview !== host { host.addSubview(panel) }
        panel.autoresizingMask = [.width, .height]
        if panel.frame != host.bounds { panel.frame = host.bounds }
        panel.isHidden = false
    }
}

@MainActor
private final class InactiveComments: NSObject {
    let panel = CommentPanel()
    private weak var owner: WorkspaceWindow?
    private let pane: UUID
    private var snapshot: [CommentThread]?

    init(owner: WorkspaceWindow, pane: UUID, resolved: Bool) {
        self.owner = owner
        self.pane = pane
        super.init()
        panel.showsResolved = resolved
        panel.close.target = self
        panel.close.action = #selector(close)
        panel.onShowMore = { [weak self] in self?.render() }
    }

    @objc private func close() {
        owner?.commentUI.closeInactive(pane)
    }

    func show(_ threads: [CommentThread]) {
        guard snapshot != threads else { return }
        snapshot = threads
        render()
    }

    private func render() {
        guard let owner, let snapshot else { return }
        let rows = CommentRows(userID: owner.syncUI.comments.userID, members: [])
        DocumentCommentList(owner: owner, pane: pane, panel: panel, rows: rows)
            .show(snapshot, drafts: nil, error: nil, loaded: true)
    }
}
