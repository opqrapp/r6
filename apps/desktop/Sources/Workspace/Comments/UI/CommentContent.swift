import AppKit

/// Build the visible rows from one snapshot. Inline conversations use the
/// highlighted text itself as the quote, while the sidebar includes a link.
@MainActor
struct CommentContent {
    let owner: WorkspaceWindow
    let panel: CommentPanel
    let drafts: CommentDrafts
    let filter: CommentFilter
    let threads: [CommentThread]
    let activity: CommentAgentActivity

    func show(here: [CommentThread], unread: Int, readError: String?, scrollToEnd: Bool) {
        panel.quote = nil
        let screen = drafts.screen
        let comments = owner.syncUI.comments
        let members = comments.members(for: owner.currentID)
        let rows = CommentRows(userID: comments.userID, members: members)
        let failed = threads.contains { $0.delivery == .failed && !$0.deleted }
        let error = readError ?? comments.syncError ?? (failed ? "전송하지 못한 댓글이 있습니다." : nil)
        panel.composer.setMembers(members, userID: comments.userID, local: comments.isLocal)
        switch screen {
        case .list:
            panel.show("댓글", filter: filter, unread: unread, resolved: nil, canEdit: owner.canComment,
                       error: error, content: list(rows, here: here, loaded: readError == nil))
        case .new(let anchor):
            panel.composer.withoutSelection = anchor.withoutSelection == true
            panel.show("새 댓글", filter: nil, unread: unread, resolved: nil, canEdit: owner.canComment,
                       error: error, content: quote(rows, anchor))
        case .thread(let id), .edit(let id, _):
            guard let thread = here.first(where: { $0.id == id }) else {
                panel.show("댓글", filter: nil, unread: unread, resolved: nil, canEdit: false, error: error,
                           content: [rows.note("댓글을 불러오지 못했습니다", "목록으로 돌아가 다시 시도하세요.")])
                return
            }
            var content = quote(rows, thread.anchor)
            panel.composer.withoutSelection = thread.anchor.withoutSelection == true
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
                let view = rows.message(message, choose: editing || !owner.canComment ? nil : choose,
                                        ranges: ranges)
                if !ranges.isEmpty { panel.matchedRow = view }
                content.append(view)
                content += activity.rows(for: message)
            }
            if let warning = activity.warning { content.append(warning) }
            if thread.deleted && owner.canComment && readError == nil {
                content.insert(rows.note("삭제된 대화", "답글을 보낼 수 없습니다. 필요한 내용을 복사한 뒤 전송을 취소하세요."), at: 0)
                if !editing && !panel.composer.input.string.isEmpty {
                    content.append(rows.unsentDraft(panel.composer.input.string))
                }
            }
            let title = editing ? "댓글 수정" : (thread.resolved ? "해결된 댓글" : "댓글")
            panel.show(title, filter: nil, unread: unread, resolved: editing ? nil : thread.resolved,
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

    private func list(_ rows: CommentRows, here: [CommentThread], loaded: Bool) -> [NSView] {
        let items = filter.conversations(threads, here: here)
        var content = [NSView]()
        if filter == .open, owner.canComment {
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
        for thread in items.prefix(panel.limit) {
            let id = thread.id
            let name = filter == .inbox ? owner.entries.first { $0.id == thread.documentID }?.name : nil
            let draft = owner.canComment && drafts.hasReply(id)
            content.append(rows.summary(thread, document: name, draft: draft) { [weak owner] in
                owner?.commentUI.open(id)
            })
        }
        if items.count > panel.limit { content.append(panel.more("댓글 더 보기")) }
        if content.isEmpty { content.append(filter.empty(rows)) }
        return content
    }
}
