import AppKit

extension CommentController {
    func compose() {
        guard let anchor else { NSSound.beep(); return }
        resume(anchor)
    }
}

extension WorkspaceWindow {
    var canComment: Bool {
        if let current, current.isPrivateTab, activeEntry == nil || current.privateActionPending { return false }
        return canEdit && syncUI.comments.canPost
    }
    var canAddComment: Bool { window?.firstResponder === editor && commentUI.anchor != nil }

    var currentCommentAnchor: CommentAnchor? {
        guard canComment else { return nil }
        return editor?.selectedCommentAnchor ?? editor?.currentRowCommentAnchor
    }

    func checkAgentProposal(_ proposal: CommentAgentProposal, thread id: String, document: String,
                            applying: Bool) throws {
        let comments = syncUI.comments
        guard canComment, canOrganize, space.access?.isDirectShare != true,
              currentID == document, commentUI.screen == .thread(id), !commentUI.isComposing,
              !store.hasPendingWrite else {
            throw WorkspaceIssue("편집을 마치고 문서의 권한과 동기화 상태를 확인하세요.")
        }
        guard let thread = try comments.threads(documentID: document, threadID: id).first,
              let message = thread.messages.first(where: { $0.id == proposal.messageID }),
              message.authorID == comments.userID,
              proposal.matches(message, in: thread, members: comments.members(for: document)) else {
            throw WorkspaceIssue("댓글이나 에이전트 설정이 바뀌었습니다. 토의를 다시 여세요.")
        }
        guard applying else { return }
        guard space.sync.status == .synced, canApplyRemote([document]) else {
            throw WorkspaceIssue("문서 편집과 동기화가 끝난 뒤 적용하세요.")
        }
        guard try store.syncVersion(document) == proposal.base else {
            throw WorkspaceIssue("문서가 바뀌었습니다. 이 제안을 거절하고 새 답글에서 다시 요청하세요.")
        }
    }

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
            let target = space.owner(of: document, preferring: self)?.window ?? self
            guard !target.importing, target.window?.attachedSheet == nil,
                  !target.commentUI.isComposing, target.editor?.hasMarkedText() != true else { return }
            if target !== self { target.window?.makeKeyAndOrderFront(nil) }
            if target.space !== space || target.currentID != document {
                try target.openDocument(document, in: space, preview: true)
            }
            guard target.space === space, target.currentID == document else { return }
            target.commentUI.open(thread, inboxMessage: message)
        } catch { showError(error) }
    }

    func submitComment(_ input: CommentDraft, for screen: CommentScreen, document: String, changed: Bool) throws -> String {
        let comments = syncUI.comments
        let draft = try screen.submission(input, members: comments.members(for: document))
        let body = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let agents = try draft.selectedAgents()
        if agents != nil, editor?.hasMarkedText() == true {
            throw WorkspaceIssue("본문의 입력을 마친 뒤 다시 보내세요.")
        }
        let id: String
        switch screen {
        case .list: throw WorkspaceIssue("토의를 선택하세요.")
        case .new(let anchor, let agent):
            try saveCommentTarget(anchor)
            if agent != nil {
                // A normal comment may follow an edited quote. An AI request needs the exact approved row.
                guard let editor, let workspace = editor.workspace,
                      let target = editor.commentHighlights.target(for: anchor, in: editor),
                      workspace.commentText(editor.outline.rows[target.row]).utf8.elementsEqual(anchor.quote.utf8) else {
                    throw WorkspaceIssue("행이 바뀌었습니다. 본문에서 다시 요청하세요.")
                }
            }
            id = try comments.add(documentID: document, anchor: anchor, body: body,
                                  mentions: draft.mentions, mentionRanges: draft.submittedRanges, agentRevisions: agents)
        case .thread(let thread):
            if agents != nil { try saveCurrent(commitInput: false) }
            let replyID = try comments.reply(to: thread, body: body, mentions: draft.mentions,
                                             mentionRanges: draft.submittedRanges, agentRevisions: agents)
            if !commentUI.isPopupOpen { commentUI.panel.pages.sent.insert(replyID) }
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

extension WorkspaceMenuCommand {
    static let addComment = Self(command: CommentCommands.add, action: #selector(WorkspaceWindow.addComment(_:))) {
        owner, _ in owner.canAddComment
    }
}
