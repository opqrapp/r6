import AppKit

/// The selection identifies the shared input, never a separate detail view.
@MainActor
struct DocumentCommentList {
    let owner: WorkspaceWindow
    let tab: UUID
    let panel: CommentPanel
    let rows: CommentRows

    func show(_ here: [CommentThread], drafts: CommentDrafts?, error: String?, loaded: Bool,
              activity: CommentAgentActivity? = nil, scrollToEnd: Bool = false) {
        guard let pane = owner.panes.contents[tab] else { return }
        panel.clearTargets()
        let transferring = panel.list.reading == nil && panel.pages.transferred != nil
        let reading = panel.list.begin(workspace: pane.space.store.id, document: pane.session.id, panel: panel)
        let selected = here.first { $0.id == drafts?.screen.threadID }
        let editing = if case .edit = drafts?.screen { true } else { false }
        let canEdit = drafts != nil && owner.canComment
        let canReply = drafts == nil ? (pane.space.access?.canEdit ?? true) && pane.space.sync.comments.canPost : canEdit
        if selected?.resolved == true { panel.showsResolved = true }
        var items = [NSView]()
        if let drafts { appendDrafts(drafts, in: here, loaded: loaded, to: &items) }

        func section(_ threads: [CommentThread]) {
            for thread in threads {
                if !items.isEmpty {
                    let separator = NSBox()
                    separator.boxType = .separator
                    items.append(separator)
                }
                let id = thread.id
                let active = selected?.id == id
                let header = header(for: thread, editable: canEdit && !editing, editor: pane.editor)
                panel.quotes.append(header)
                if active {
                    panel.quote = header
                    panel.selectedRow = header.row
                }
                items.append(header.row)

                let messages = CommentMessages(owner: owner, panel: panel, rows: rows,
                                               activity: active && !editing ? activity : nil)
                append(thread, reading: reading, messages: messages, editable: canEdit && !editing,
                       screen: drafts?.screen, to: &items)
                if active, let warning = activity?.warning { items.append(warning) }
                let body = drafts?.replyBody(id)
                if active && canEdit && !thread.deleted && (editing || !thread.resolved) {
                    items.append(panel.inlineReply)
                } else if canReply && !thread.deleted && !thread.resolved {
                    let reply = rows.reply(draft: body) { [weak owner, tab] in
                        guard let owner, owner.focusDiscussionTab(tab) else { return }
                        owner.commentUI.reply(to: id)
                    }
                    reply.identifier = .init("reply-" + id)
                    items.append(reply)
                } else {
                    messages.appendRecovery(thread, body: active || canEdit ? body : nil, to: &items)
                }
            }
        }
        section(CommentFilter.open.conversations(here))
        let resolved = CommentFilter.resolved.conversations(here)
        if !resolved.isEmpty {
            items.append(panel.resolvedSection(count: resolved.count))
            if panel.showsResolved { section(resolved) }
        } else if items.isEmpty && loaded {
            items.append(rows.note("아직 토의가 없습니다", canEdit ? "본문을 선택해 댓글을 남겨 보세요." : ""))
        }
        panel.show(editing ? "댓글 수정" : "토의", listing: selected == nil,
                   resolved: editing ? nil : selected?.resolved, canEdit: canEdit && selected?.deleted != true,
                   error: error, content: items, scrollToEnd: scrollToEnd && selected != nil && !transferring,
                   editing: editing)
    }

    private func header(for thread: CommentThread, editable: Bool, editor: OutlineEditor) -> CommentQuote {
        let id = thread.id
        let anchor = thread.anchor
        var resolve: CommentResolveButton?
        if editable && !thread.deleted {
            resolve = CommentResolveButton(resolved: thread.resolved) { [weak owner] in
                owner?.commentUI.resolveThread(id)
            }
        }
        let header = rows.discussionHeader(anchor, resolve: resolve) { [weak owner, tab] in
            guard let owner, owner.focusDiscussionTab(tab) else { return }
            owner.commentUI.reveal(anchor)
        }
        header.row.identifier = .init("discussion-" + id)
        header.refresh(in: editor)
        return header
    }

    private func append(_ thread: CommentThread, reading: DiscussionReading, messages: CommentMessages,
                        editable: Bool, screen: CommentScreen?, to items: inout [NSView]) {
        let id = thread.id
        let all = thread.messages
        var target = panel.inboxMessage ?? panel.pages.transferred
        if let hit = panel.findHit, case .comment(_, let message) = hit.item.id.target { target = message }
        if case .edit(id, let message) = screen { target = message }
        let index = target.flatMap { id in all.firstIndex { $0.id == id } }
        let page = reading.page(for: id, total: all.count, target: index) { i in
            panel.pages.sent.contains(all[i].id) || all[i].delivery != .sent
        }
        for i in page.prefix {
            messages.append(all[i], in: thread, editable: editable, to: &items)
        }
        if let hidden = page.firstHidden {
            let first = all[hidden].id
            let total = all.count
            let start = page.batchStart
            let more = rows.moreComments(shown: page.shown, total: total) { [weak panel] in
                guard let panel else { return }
                panel.list.expand(id, shown: start, total: total, first: first, panel: panel)
            }
            more.identifier = .init("more-" + id)
            items.append(more)
        }
        for i in page.extra {
            messages.append(all[i], in: thread, editable: editable, to: &items)
        }
    }

    private func appendDrafts(_ drafts: CommentDrafts, in here: [CommentThread], loaded: Bool,
                              to items: inout [NSView]) {
        guard owner.canComment else {
            for body in drafts.readOnlyDrafts { items.append(rows.copyableDraft(body)) }
            return
        }
        if loaded {
            for draft in drafts.missingDrafts(in: here) {
                items.append(rows.unsentDraft(draft.body, editing: draft.editing))
            }
        }
        for (anchor, agent, body) in drafts.newComments {
            let preview = agent.map { $0.token + " " + body } ?? body
            items.append(rows.draft(anchor, body: preview) { [weak owner] in
                owner?.commentUI.resume(anchor, agent: agent)
            })
        }
    }
}

private extension WorkspaceWindow {
    func focusDiscussionTab(_ tab: UUID) -> Bool {
        if paneLayout.activeTab?.id != tab { activateTab(tab, focusEditor: false) }
        return paneLayout.activeTab?.id == tab
    }
}
