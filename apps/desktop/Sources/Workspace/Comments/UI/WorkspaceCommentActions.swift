import AppKit

extension WorkspaceWindow {
    var canComment: Bool { canEdit && syncUI.comments.canPost }

    @objc func toggleInbox(_ sender: Any?) { selectPanel(.comments) }
    @objc func toggleComments(_ sender: Any?) { commentUI.toggleDocument() }
    @objc func addComment(_ sender: Any?) { commentUI.compose() }

    func openInboxItem(thread: String, message: String) {
        guard !importing, window?.attachedSheet == nil, !panes.switching,
              !commentUI.isComposing, editor?.hasMarkedText() != true else { return }
        do {
            guard let current = try syncUI.comments.threads(threadID: thread).first,
                  current.inboxItem?.message.id == message, paneNames[current.documentID] != nil else { return }
            let document = current.documentID
            let target = panes.preferred(document, in: paneLayout) != nil ? self :
                paneWindows.first { panes.preferred(document, in: $0.paneLayout) != nil } ?? self
            guard !target.importing, target.window?.attachedSheet == nil,
                  !target.commentUI.isComposing, target.editor?.hasMarkedText() != true else { return }
            if target !== self { target.window?.makeKeyAndOrderFront(nil) }
            if target.currentID != document { try target.openDocument(document, preview: true) }
            guard target.currentID == document else { return }
            target.commentUI.open(thread, inboxMessage: message)
        } catch { showError(error) }
    }

    func submitComment(_ draft: CommentDraft, for screen: CommentScreen, document: String, changed: Bool) throws -> String {
        let comments = syncUI.comments
        let body = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let agents = try draft.selectedAgents()
        let id: String
        switch screen {
        case .list: throw WorkspaceIssue("댓글을 선택하세요.")
        case .new(let anchor):
            try saveCurrent()
            guard editor?.hasCommentTarget(anchor, requireAll: true) == true else {
                throw WorkspaceIssue("원문이 바뀌어 위치를 찾지 못했습니다. 본문에서 다시 선택해 주세요.")
            }
            id = try comments.add(documentID: document, anchor: anchor, body: body,
                                  mentions: draft.mentions, mentionRanges: draft.submittedRanges, agentRevisions: agents)
        case .thread(let thread):
            try comments.reply(to: thread, body: body, mentions: draft.mentions,
                               mentionRanges: draft.submittedRanges, agentRevisions: agents)
            id = thread
        case .edit(let thread, let message):
            if changed {
                try comments.edit(message, in: thread, body: body, mentions: draft.mentions,
                                  mentionRanges: draft.submittedRanges, agentRevisions: agents)
            }
            id = thread
        }
        return id
    }
}
