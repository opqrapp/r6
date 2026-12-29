import AppKit

extension WorkspaceWindow {
    var updateRestartIssue: String? {
        if let issue = editingIssue(then: "다시 시작하세요.") { return issue }
        if panel.organizations.hasInvitationDrafts {
            return "‘\(displayName)’에서 작성 중인 초대를 보내거나 초안을 지워 주세요."
        }
        if !panel.organizations.agentEdits.isEmpty {
            return "‘\(displayName)’에서 에이전트 설정 변경을 저장하거나 취소하세요."
        }
        if panel.settings.hasReplacementDraft {
            return "‘\(displayName)’의 설정에서 입력 치환 변경을 저장하거나 취소하세요."
        }
        if panel.find.linkEditor != nil {
            return "‘\(displayName)’에서 문서 링크 입력을 마치거나 취소하세요."
        }
        for content in panes.contents.values {
            if let issue = content.editor.updateRestartIssue { return "‘\(displayName)’에서 " + issue }
        }
        return nil
    }
}

extension OutlineEditor {
    var updateRestartIssue: String? {
        guard canFollow, !isPreparingImagePaste else { return "진행 중인 입력이나 편집을 마쳐 주세요." }
        if let bar = selectionTools?.bar, bar.editingLink || bar.hasLinkDraft {
            return "링크 편집을 마치거나 취소하세요."
        }
        return nil
    }
}
