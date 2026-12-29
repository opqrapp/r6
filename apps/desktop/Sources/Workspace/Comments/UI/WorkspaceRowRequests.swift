import AppKit

extension WorkspaceWindow {
    func configureRowRequests() {
        guard let editor else { return }
        let requests = editor.rowRequests
        let comments = syncUI.comments
        let previous = requests.uniqueAgents
        defer { if previous != requests.uniqueAgents { editor.needsDisplay = true } }
        guard canComment, !comments.isLocal, let document = currentID else {
            requests.onPick = nil
            requests.onOpen = nil
            requests.canPick = nil
            requests.choices = []
            return
        }
        requests.choices = comments.rowRecipients(for: document)
        requests.onOpen = { [weak comments] in comments?.refreshMembers() }
        requests.canPick = { [weak self, weak editor, weak comments] person in
            guard let self, let editor, let comments, self.editor === editor, currentID == document,
                  syncUI.comments === comments, canComment, !commentUI.isComposing,
                  !importing, !panes.switching, window?.attachedSheet == nil else { return false }
            return comments.rowRecipients(for: document).contains(person)
        }
        requests.onPick = { [weak self, weak editor, weak comments] anchor, person in
            guard let self, let editor, let comments, self.editor === editor, currentID == document,
                  syncUI.comments === comments, canComment else { return }
            if person.member.isAgent {
                commentUI.resume(anchor, agent: person)
                return
            }
            do {
                try saveCommentTarget(anchor)
                try comments.assign(person, anchor: anchor, document: document)
            } catch { editor.warn(error.localizedDescription) }
        }
    }

    func saveCommentTarget(_ anchor: CommentAnchor) throws {
        try saveCurrent()
        guard editor?.hasCommentTarget(anchor, requireAll: true) == true else {
            throw WorkspaceIssue("원문이 바뀌어 위치를 찾지 못했습니다. 본문에서 다시 선택해 주세요.")
        }
    }
}
