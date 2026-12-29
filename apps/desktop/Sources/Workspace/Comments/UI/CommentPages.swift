import AppKit

/// Paging through an anchored popup is independent of the document’s saved prefixes.
struct CommentPages {
    fileprivate static let size = 40
    fileprivate var limit = Self.size
    fileprivate var previousCount = 0
    var resolved = false
    var sent = Set<String>()
    var transferred: String?

    mutating func resetPopup() {
        limit = Self.size
        previousCount = 0
    }
}

extension CommentPanel {
    var limit: Int { pages.limit }

    func showsUnread(_ thread: CommentThread) -> Bool {
        guard let item = thread.inboxItem, item.unread else { return false }
        return isPopup || list.arrangedSubviews.contains { $0.identifier?.rawValue == "comment-" + item.message.id }
    }

    func page(_ messages: [CommentMessage]) -> ArraySlice<CommentMessage> {
        // Don't evict earlier replies while someone is reading them.
        if !atEnd, pages.previousCount > 0, pages.previousCount < messages.count {
            let first = max(0, pages.previousCount - limit)
            pages.limit = max(limit, messages.count - first)
        }
        var target = inboxMessage
        if let hit = findHit, case .comment(_, let id) = hit.item.id.target { target = id }
        if let id = target, let index = messages.firstIndex(where: { $0.id == id }) {
            pages.limit = max(limit, messages.count - index)
        }
        pages.previousCount = messages.count
        return messages.suffix(limit)
    }

    func resolvedSection(count: Int) -> NSButton {
        let title = " 해결됨 " + String(count)
        let button = WorkspaceButton(title, target: self, action: #selector(toggleResolved))
        button.isBordered = false
        button.alignment = .left
        button.font = .r6Font(ofSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: showsResolved ? "chevron.down" : "chevron.right",
                               accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.contentTintColor = .padoSecondary
        button.setAccessibilityLabel(title + (showsResolved ? " 접기" : " 펼치기"))
        return button
    }

    @objc private func toggleResolved() {
        showsResolved.toggle()
        if pages.resolved && !showsResolved { onCollapseResolved?() }
        else { onShowMore?() }
        list.scheduleSave(self)
    }

    func more(_ title: String) -> NSButton {
        WorkspaceButton(title, target: self, action: #selector(showMore))
    }

    @objc private func showMore() {
        let (next, overflow) = limit.addingReportingOverflow(CommentPages.size)
        guard !overflow else { return }
        pages.limit = next
        onShowMore?()
    }
}
