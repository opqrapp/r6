import AppKit

enum SidebarNameFailure: Error {
    case invalidName(String)
    case unavailable(String)
    case save(WorkspaceWindow, DocumentSession, Error)
}

extension InlineNameEditor {
    func showSubmissionError(_ error: Error) {
        switch error {
        case SidebarNameFailure.invalidName(let message):
            showError(message)
        case SidebarNameFailure.save(let owner, let session, let cause):
            showSaveFailure(in: owner, session: session, cause: cause)
        case SidebarNameFailure.unavailable(let message):
            showUnavailable(message)
        case AccountError.rejected(403), SyncFailure.rejected(403):
            showUnavailable("이 위치에 항목을 만들거나 이름을 바꿀 권한이 없습니다. 관리자에게 편집 권한을 요청해 주세요.")
        case AccountError.notFound:
            showUnavailable(error.localizedDescription)
        case SyncFailure.temporary, is URLError:
            showRetry("서버에 연결할 수 없습니다. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.")
        case SyncFailure.busy:
            showRetry("진행 중인 작업을 마친 뒤 다시 시도해 주세요.")
        default:
            showRetry(error.localizedDescription)
        }
    }

    private func showRetry(_ message: String) {
        showError(message, title: "작업을 완료하지 못했습니다", action: "다시 시도") { [weak self] in
            self?.submit()
        }
    }

    private func showUnavailable(_ message: String) {
        showError(message, title: "이 위치에서 계속할 수 없습니다", action: "입력 취소") { [weak self] in
            self?.cancel()
        }
    }

    private func showSaveFailure(in owner: WorkspaceWindow, session: DocumentSession, cause: Error) {
        let name = owner.paneNames[session.id] ?? "제목 없음"
        let display = name.count > 32 ? String(name.prefix(32)) + "…" : name
        let message = "‘\(display)’ 문서를 저장하지 못해 새 항목을 만들지 않았습니다. " + cause.localizedDescription
            + "\n\n입력한 이름은 그대로 있습니다. 문서를 ⌘S로 저장한 뒤 이름 칸에서 Return을 눌러 주세요."
        showError(message, title: "열린 문서를 확인해 주세요", action: "문서로 돌아가기") { [weak owner, weak session] in
            guard let owner, let session, owner.panes.session(for: session.id) === session else { return }
            for target in owner.paneWindows {
                guard let pane = target.panes.preferred(session.id, in: target.paneLayout) else { continue }
                target.window?.makeKeyAndOrderFront(nil)
                target.activatePane(pane)
                return
            }
        }
    }
}
