import AppKit

/// The active tab shares its composer with the popover. Other visible tabs
/// keep interactive lists, never a second copy of an unsent reply.
@MainActor
final class DocumentCommentPanes {
    private unowned let owner: WorkspaceWindow
    private var expanded = [UUID: Reading]()
    private var previews = [UUID: InactiveComments]()

    struct Reading {
        let document: String
        var thread: String?
        var composing: CommentScreen?
        var inboxMessage: String?
    }

    init(owner: WorkspaceWindow) {
        self.owner = owner
    }

    private weak var displayedLog: WorkspaceComments?

    func switchLog(to log: WorkspaceComments) -> Bool {
        defer { displayedLog = log }
        return displayedLog !== log
    }

    var current: Reading? {
        guard let tab = owner.paneLayout.activeTab?.id, let value = expanded[tab],
              value.document == owner.currentID else { return nil }
        return value
    }

    func restore(_ drafts: CommentDrafts, panel: CommentPanel, threads: [CommentThread]) {
        panel.startAtTop()
        panel.showsResolved = false
        guard let reading = current else { return }
        if let id = reading.thread, threads.contains(where: { $0.id == id && $0.documentID == drafts.document }) {
            panel.inboxMessage = reading.inboxMessage
            drafts.show(.thread(id))
        } else if let composing = reading.composing, owner.canComment {
            drafts.show(composing)
        }
    }

    func remember(_ tab: UUID?, panel: CommentPanel, screen: CommentScreen) {
        guard let tab, !panel.isHidden, !panel.isPopup else { return }
        expanded[tab]?.thread = screen.threadID
        if case .new = screen { expanded[tab]?.composing = screen }
        else { expanded[tab]?.composing = nil }
        expanded[tab]?.inboxMessage = panel.inboxMessage
    }

    func close(_ tab: UUID?) {
        guard let tab else { return }
        expanded[tab] = nil
        removePreview(tab)
    }

    private func removePreview(_ tab: UUID) {
        guard let preview = previews.removeValue(forKey: tab) else { return }
        preview.panel.endReading()
        preview.panel.removeFromSuperview()
    }

    func expand() {
        guard current == nil, let tab = owner.paneLayout.activeTab?.id, let document = owner.currentID else { return }
        expanded[tab] = Reading(document: document)
    }

    func update(_ threads: [CommentThread], panel: CommentPanel, active: UUID?, drafts: CommentDrafts) {
        let screen = drafts.screen
        let layout = owner.paneLayout
        let visible = Set(layout.groups.map(\.active))
        let selected = layout.activeTab?.id
        for (id, saved) in expanded where layout.group(for: id) == nil ||
                owner.panes.contents[id]?.session.id != saved.document {
            close(id)
        }
        for id in previews.keys where !visible.contains(id) || (id == selected && !panel.isPopup) {
            removePreview(id)
        }
        for group in layout.groups {
            let id = group.active
            guard let tile = owner.paneView.tiles[group.id], let content = owner.panes.contents[id] else { continue }
            let document = content.session.id
            let sameLog = content.space === owner.space && content.session.isPrivateTab == owner.current?.isPrivateTab
            let source = sameLog ? threads : content.space.cachedThreads(privateTab: content.session.isPrivateTab)
            let here = source.filter { $0.documentID == document }
            var anchors = [String: CommentAnchor]()
            for thread in here where !thread.resolved && !thread.deleted {
                anchors[thread.id] = thread.anchor.displayAnchor
            }
            let draft = drafts.hasDraft(workspace: content.space.store.id, document: document)
            tile.showComments(count: anchors.count, expanded: expanded[id] != nil, draft: draft)
            let focused = id == selected && id == active
            if focused, case .new(let anchor, _) = screen { anchors["draft"] = anchor.displayAnchor }
            content.editor.setCommentHighlights(anchors, active: focused ? screen.threadID ?? "draft" : nil)
            guard expanded[id] != nil else { continue }
            let host = tile.commentHost
            // A new selection can use the floating input above an already open list.
            if id == selected && !panel.isPopup {
                if focused { attach(panel, to: host) }
            } else {
                let preview = previews[id] ?? InactiveComments(owner: owner, tab: id)
                previews[id] = preview
                attach(preview.panel, to: host)
                preview.show(here)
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
    private let tab: UUID
    private var snapshot: [CommentThread]?

    init(owner: WorkspaceWindow, tab: UUID) {
        self.owner = owner
        self.tab = tab
        super.init()
        panel.close.target = self
        panel.close.action = #selector(close)
        panel.onShowMore = { [weak self] in self?.render() }
    }

    @objc private func close() {
        owner?.commentUI.closeInactive(tab)
    }

    func show(_ threads: [CommentThread]) {
        guard snapshot != threads else { return }
        snapshot = threads
        render()
    }

    private func render() {
        guard let owner, let snapshot, let content = owner.panes.contents[tab] else { return }
        let rows = CommentRows(userID: content.space.sync.comments.userID, members: [])
        DocumentCommentList(owner: owner, tab: tab, panel: panel, rows: rows)
            .show(snapshot, drafts: nil, error: nil, loaded: true)
    }
}
