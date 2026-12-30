import Foundation

struct DiscussionAction {
    let command: UInt64
    let threadID: String
    let documentID: String
    let message: CommentMessage?
    let recipient: CommentMention?

    @MainActor
    func perform(_ command: UInt64, thread: CommentThread, source: WorkspaceComments, text: String) throws {
        guard self.command == command, source.canPost, !thread.deleted,
              thread.id == threadID, thread.documentID == documentID else { throw WorkspaceStoreError.conflict }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw WorkspaceStoreError.invalidEntry }
        if let recipient {
            guard command == 532, !thread.resolved, source.rowRecipients(for: documentID).contains(recipient) else {
                throw WorkspaceIssue("멘션 대상을 다시 선택하세요.")
            }
            let draft = CommentDraft(recipient: recipient, text: value)
            try source.reply(to: threadID, body: draft.body, mentions: draft.mentions,
                             mentionRanges: draft.submittedRanges, agentRevisions: draft.selectedAgents())
            return
        }
        guard let message, message.delivery == .sent, message.authorID == source.userID,
              !message.deleted, thread.messages.contains(message) else {
            throw WorkspaceIssue("댓글이 변경되었습니다. 내용을 다시 확인하세요.")
        }
        if command == 531 {
            guard value == "삭제" else { throw WorkspaceIssue("삭제하려면 ‘삭제’를 입력하세요.") }
            try source.delete(message.id, in: threadID)
        } else if command == 530 {
            let previous = source.editDraft(for: message, document: documentID)
            let draft = CommentDraft(body: value, recipients: previous.recipients)
            try source.edit(message.id, in: threadID, body: draft.body, mentions: draft.mentions,
                            mentionRanges: draft.submittedRanges, agentRevisions: draft.selectedAgents())
        } else {
            throw WorkspaceStoreError.invalidEntry
        }
    }
}

extension DesktopService {
    func messageRows(_ thread: CommentThread, source: WorkspaceComments, writable: Bool) -> [DesktopRow] {
        var rows = [DesktopRow]()
        if discussions.actions.count >= 512 { discussions.actions.removeAll(keepingCapacity: true) }
        func key(_ command: UInt64, message: CommentMessage? = nil, recipient: CommentMention? = nil) -> UInt64 {
            let key = issueID()
            discussions.actions[key] = DiscussionAction(command: command, threadID: thread.id,
                                                        documentID: thread.documentID, message: message,
                                                        recipient: recipient)
            return key
        }
        for message in thread.messages where !message.deleted {
            let mine = message.authorID == source.userID
            var author = mine ? "나" : message.authorEmail
            if message.isAgent { author += " · 에이전트" }
            if message.edited { author += " · 수정됨" }
            if message.delivery == .pending { author += " · 전송 대기" }
            if message.delivery == .failed { author += " · 전송 실패" }
            rows.append(DesktopRow(message.body, author))
            guard writable && mine && message.delivery == .sent else { continue }
            let quote = String(message.body.prefix(24))
            rows.append(DesktopRow("내 댓글 수정…", message.body, op: 530, a: key(530, message: message)))
            rows.append(DesktopRow("내 댓글 삭제…", "‘\(quote)’ · 참여자에게서 삭제", op: 531,
                                   a: key(531, message: message)))
        }
        if writable && !thread.resolved {
            for person in source.rowRecipients(for: thread.documentID) {
                let role = person.member.isAgent ? "답글로 에이전트 호출" : "답글로 멘션"
                rows.append(DesktopRow(person.token + "에게 답글 쓰기", role, op: 532, a: key(532, recipient: person)))
            }
        }
        return rows
    }
}
