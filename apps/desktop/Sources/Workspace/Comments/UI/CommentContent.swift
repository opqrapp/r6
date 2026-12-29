import AppKit

@MainActor
struct CommentContent {
    let owner: WorkspaceWindow
    let panel: CommentPanel
    let drafts: CommentDrafts
    let activity: CommentAgentActivity

    func show(here: [CommentThread], readError: String?, scrollToEnd: Bool) {
        panel.clearTargets()
        guard let tab = owner.paneLayout.activeTab?.id else { return }
        let comments = owner.syncUI.comments
        let members = comments.members(for: owner.currentID)
        let rows = CommentRows(userID: comments.userID, members: members)
        let failed = here.contains { $0.delivery == .failed && !$0.deleted }
        let error = readError ?? comments.syncError ?? (failed ? "댓글 전송 실패" : nil)
        panel.composer.setMembers(members, userID: comments.userID, local: comments.isLocal)
        if case .new(let anchor, let agent) = drafts.screen {
            panel.endReading()
            let content = panel.isPopup ? [] : [quote(rows, anchor)]
            let title = agent.map { "AI · \($0.token)에게 요청" } ?? "새 댓글"
            panel.show(title, resolved: nil, canEdit: owner.canComment, error: error, content: content)
            if agent != nil && readError != nil { panel.retry.isHidden = true }
            return
        }
        if !panel.isPopup {
            let list = DocumentCommentList(owner: owner, tab: tab, panel: panel, rows: rows)
            list.show(here, drafts: drafts, error: error, loaded: readError == nil,
                      activity: activity, scrollToEnd: scrollToEnd)
            return
        }
        guard let thread = here.first(where: { $0.id == drafts.screen.threadID }),
              let first = thread.messages.first else {
            panel.show("토의", resolved: nil, canEdit: false, error: error,
                       content: [rows.note("토의를 불러오지 못했습니다", "목록에서 다시 시도하세요.")])
            return
        }
        let editing = drafts.screen != .thread(thread.id)
        let canEdit = owner.canComment && !thread.deleted
        let page = panel.page(thread.messages)
        let messages = CommentMessages(owner: owner, panel: panel, rows: rows, activity: editing ? nil : activity)
        var content = [NSView]()
        func append(_ message: CommentMessage, initial: Bool) {
            let citation = initial && panel.showsPopupQuote ? quote(rows, thread.anchor) : nil
            messages.append(message, in: thread, editable: !editing && owner.canComment,
                            citation: citation, popupActions: initial && !editing, to: &content)
        }
        append(first, initial: true)
        if page.startIndex > 1 { content.append(panel.more("이전 댓글 보기")) }
        for message in page where message.id != first.id { append(message, initial: false) }
        if let warning = activity.warning { content.append(warning) }
        if !editing && (!canEdit || thread.resolved) {
            messages.appendRecovery(thread, body: panel.composer.input.string, to: &content)
        }
        panel.show(editing ? "댓글 수정" : "토의", resolved: editing ? nil : thread.resolved,
                   canEdit: canEdit, error: error, content: content, scrollToEnd: scrollToEnd, editing: editing)
    }

    private func quote(_ rows: CommentRows, _ anchor: CommentAnchor) -> NSView {
        let quote = rows.quote(anchor) { [weak owner] in owner?.commentUI.reveal(anchor) }
        quote.refresh(in: owner.editor)
        panel.quote = quote
        return quote.button
    }
}

/// Popup and document rows share selection, action checks and delivery recovery.
@MainActor
struct CommentMessages {
    let owner: WorkspaceWindow
    let panel: CommentPanel
    let rows: CommentRows
    let activity: CommentAgentActivity?

    func append(_ message: CommentMessage, in thread: CommentThread, editable: Bool,
                citation: NSView? = nil, popupActions: Bool = false, to content: inout [NSView]) {
        let id = thread.id
        let messageID = message.id
        let choose: (CommentAction) -> Void = { [weak owner] action in
            owner?.commentUI.manage(action, messageID: messageID, in: id)
        }
        let ranges = highlights(message, thread: id)
        let view = rows.message(message, choose: editable ? choose : nil, ranges: ranges,
                                quote: citation, popupActions: popupActions)
        view.identifier = .init("comment-" + messageID)
        if !ranges.isEmpty { panel.matchedRow = view }
        content.append(view)
        if let activity { content += activity.rows(for: message, in: thread, using: rows) }
    }

    func appendRecovery(_ thread: CommentThread, body: String?, to content: inout [NSView]) {
        if thread.deleted && owner.canComment {
            content.append(rows.note("삭제된 토의", "필요한 내용을 복사한 뒤 전송을 취소하세요."))
        }
        guard let body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        content.append(thread.deleted ? rows.unsentDraft(body) : rows.copyableDraft(body))
    }

    private func highlights(_ message: CommentMessage, thread: String) -> [NSRange] {
        guard !message.deleted else { return [] }
        if message.id == panel.inboxMessage { return [NSRange(location: 0, length: message.body.utf16.count)] }
        guard let hit = panel.findHit, hit.item.id.target == .comment(thread: thread, message: message.id),
              message.body.utf8.elementsEqual(hit.item.text.utf8) else { return [] }
        return hit.ranges
    }
}
