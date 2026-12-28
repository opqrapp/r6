import AppKit

/// Build the visible rows from one snapshot. Inline conversations use the
/// highlighted text itself as the quote, while the document panel includes a link.
@MainActor
struct CommentContent {
    let owner: WorkspaceWindow
    let panel: CommentPanel
    let drafts: CommentDrafts
    let activity: CommentAgentActivity

    func show(here: [CommentThread], readError: String?, scrollToEnd: Bool) {
        panel.quote = nil
        panel.matchedRow = nil
        let screen = drafts.screen
        let comments = owner.syncUI.comments
        let members = comments.members(for: owner.currentID)
        let rows = CommentRows(userID: comments.userID, members: members)
        let failed = here.contains { $0.delivery == .failed && !$0.deleted }
        let error = readError ?? comments.syncError ?? (failed ? "전송하지 못한 댓글이 있습니다." : nil)
        panel.composer.setMembers(members, userID: comments.userID, local: comments.isLocal)
        switch screen {
        case .list:
            guard let tab = owner.paneLayout.activeTab?.id else { return }
            DocumentCommentList(owner: owner, tab: tab, panel: panel, rows: rows)
                .show(here, drafts: owner.canComment ? drafts : nil, error: error, loaded: readError == nil)
        case .new(let anchor):
            panel.show("새 댓글", resolved: nil, canEdit: owner.canComment,
                       error: error, content: quote(rows, anchor))
        case .thread(let id), .edit(let id, _):
            guard let thread = here.first(where: { $0.id == id }) else {
                panel.show("댓글", resolved: nil, canEdit: false, error: error,
                           content: [rows.note("댓글을 불러오지 못했습니다", "목록으로 돌아가 다시 시도하세요.")])
                return
            }
            var content = quote(rows, thread.anchor)
            let page = panel.page(thread.messages)
            if page.startIndex > 0 { content.append(panel.more("이전 답글 보기")) }
            let editing = screen != .thread(id)
            for message in page {
                let messageID = message.id
                let choose: (CommentAction) -> Void = { [weak owner] in
                    owner?.commentUI.manage($0, messageID: messageID, in: id)
                }
                var ranges: [NSRange] = []
                if let hit = panel.findHit, hit.item.id.target == .comment(thread: id, message: messageID),
                   !message.deleted, message.body.utf8.elementsEqual(hit.item.text.utf8) {
                    ranges = hit.ranges
                }
                if messageID == panel.inboxMessage && !message.deleted {
                    ranges = [NSRange(location: 0, length: message.body.utf16.count)]
                }
                let view = rows.message(message, choose: editing || !owner.canComment ? nil : choose,
                                        ranges: ranges)
                if !ranges.isEmpty { panel.matchedRow = view }
                content.append(view)
                if !editing { content += activity.rows(for: message, in: thread, using: rows) }
            }
            if let warning = activity.warning { content.append(warning) }
            if thread.deleted && owner.canComment && readError == nil {
                content.insert(rows.note("삭제된 대화", "답글을 보낼 수 없습니다. 필요한 내용을 복사한 뒤 전송을 취소하세요."), at: 0)
                if !editing && !panel.composer.input.string.isEmpty {
                    content.append(rows.unsentDraft(panel.composer.input.string))
                }
            }
            let title = editing ? "댓글 수정" : (thread.resolved ? "해결된 댓글" : "댓글")
            panel.show(title, resolved: editing ? nil : thread.resolved,
                       canEdit: owner.canComment && !thread.deleted, error: error, content: content,
                       scrollToEnd: scrollToEnd, editing: editing)
        }
    }

    private func quote(_ rows: CommentRows, _ anchor: CommentAnchor) -> [NSView] {
        guard !panel.isPopup else { return [] }
        let quote = rows.quote(anchor) { [weak owner] in owner?.commentUI.reveal(anchor) }
        quote.refresh(in: owner.editor)
        panel.quote = quote
        return [quote.button]
    }
}

@MainActor
struct DocumentCommentList {
    let owner: WorkspaceWindow
    let tab: UUID
    let panel: CommentPanel
    let rows: CommentRows

    func show(_ here: [CommentThread], drafts: CommentDrafts?, error: String?, loaded: Bool) {
        var content = [NSView]()
        if let drafts {
            if loaded {
                for draft in drafts.missingDrafts(in: here) {
                    content.append(rows.unsentDraft(draft.body, editing: draft.editing))
                }
            }
            for (anchor, body) in drafts.newComments {
                content.append(rows.draft(anchor, body: body) { [weak owner] in
                    owner?.commentUI.resume(anchor)
                })
            }
        }
        let open = CommentFilter.open.conversations(here)
        let resolved = CommentFilter.resolved.conversations(here)
        func appendSection(_ items: [CommentThread]) {
            for thread in items.prefix(panel.limit) {
                let id = thread.id
                content.append(rows.summary(thread, draft: drafts?.hasReply(id) == true) { [weak owner, tab] in
                    guard let owner else { return }
                    if owner.paneLayout.activeTab?.id != tab { owner.activateTab(tab) }
                    guard owner.paneLayout.activeTab?.id == tab else { return }
                    owner.commentUI.open(id)
                })
            }
            if items.count > panel.limit { content.append(panel.more("댓글 더 보기")) }
        }
        appendSection(open)
        if content.isEmpty {
            let hint = owner.canComment ? "본문을 선택하고 댓글 버튼을 누르거나 ⇧⌘M을 누르세요." : ""
            content.append(rows.note("진행 중인 댓글이 없습니다", hint))
        }
        if !resolved.isEmpty {
            content.append(panel.resolvedSection(count: resolved.count))
            if panel.showsResolved { appendSection(resolved) }
        }
        // A deleted thread can still have a failed reply that needs recovery.
        let count = open.count { !$0.deleted }
        panel.show("문서 댓글 · 진행 중 " + String(count), listing: true, resolved: nil,
                   canEdit: owner.canComment && drafts != nil, error: error, content: content)
    }
}
