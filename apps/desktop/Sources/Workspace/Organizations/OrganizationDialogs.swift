import AppKit

enum OrganizationChange {
    case create(String)
    case add(String, to: AccountOrganization)
    case remove(OrganizationMember, from: AccountOrganization)
    case leave(AccountOrganization)
    case delete(AccountOrganization)
}

extension OrganizationSidebar {
    @objc func createGroup() {
        guard create.isEnabled else { return }
        let alert = NSAlert()
        alert.messageText = "새 조직 만들기"
        alert.informativeText = "관리자로서 멤버를 추가하고 워크스페이스를 만들 수 있습니다."
        let field = alert.workspaceInput("조직 이름")
        alert.addButton(withTitle: "만들기")
        alert.addButton(withTitle: "취소")
        present(alert, for: nil, accepting: .alertFirstButtonReturn) {
            .create(try AccountAPI.organizationName(field.stringValue))
        }
    }

    @objc func addPerson() {
        guard canChange, canManage, let group = selected else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(selectedTitle)’에 멤버 추가"
        alert.informativeText = "같은 서버에 로그인한 계정의 이메일을 입력하세요. 추가한 사람은 이 조직의 모든 워크스페이스와 과거 기록을 보고 문서를 편집할 수 있습니다. 기존 개별 공유 권한은 조직 권한으로 대체됩니다."
        let field = alert.workspaceInput("멤버 이메일")
        alert.addButton(withTitle: "추가")
        alert.addButton(withTitle: "취소")
        present(alert, for: group, accepting: .alertFirstButtonReturn) {
            .add(try AccountAPI.invitationEmail(field.stringValue), to: group)
        }
    }

    func confirmRemoval(_ person: OrganizationMember) {
        guard canChange, canManage, let group = selected, person.role == "member",
              members.contains(person), person.userID != panel?.explorerLibrary?.api.userID else { return }
        let label = person.accountLabel(in: members)
        confirm("‘\(selectedTitle)’에서 멤버를 내보낼까요?",
                "\(label) 계정은 이 조직의 모든 워크스페이스에 접근할 수 없게 됩니다. 이미 받은 사본은 기기에 남을 수 있습니다.",
                button: "내보내기", change: .remove(person, from: group))
    }

    @objc func confirmExit() {
        guard canChange, !personal, let group = selected else { return }
        if group.role == "member" {
            confirm("‘\(selectedTitle)’ 조직에서 나갈까요?",
                    "이 조직의 모든 워크스페이스에 접근할 수 없게 됩니다. 미전송 편집은 이 Mac에 남습니다. 다시 참여하려면 관리자가 추가해야 합니다.",
                    button: "나가기", change: .leave(group))
        } else if canManage {
            guard let library = panel?.explorerLibrary else { return }
            let spaces = library.choices.filter { $0.organizationID == group.id }
            if spaces.contains(where: { $0.remote != nil || $0.copy?.remoteID != nil }) {
                let alert = NSAlert()
                alert.messageText = "‘\(selectedTitle)’에 워크스페이스가 남아 있습니다."
                alert.informativeText = "동기화를 마친 뒤 탐색기에서 모든 워크스페이스를 휴지통으로 옮기세요."
                alert.addButton(withTitle: "확인")
                if let window { alert.beginSheetModal(for: window) }
                return
            }
            var detail = "모든 멤버가 조직에서 제외됩니다. 조직과 휴지통의 워크스페이스는 앱에서 복원할 수 없습니다."
            if !spaces.isEmpty {
                detail += "\n\n등록 대기 중인 사본은 이 Mac에 남지만 이 조직에 다시 등록할 수 없습니다."
            }
            confirm("‘\(selectedTitle)’ 조직을 삭제할까요?", detail, button: "조직 삭제", change: .delete(group))
        }
    }

    private func confirm(_ title: String, _ detail: String, button: String, change: OrganizationChange) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: button).hasDestructiveAction = true
        present(alert, for: selected, accepting: .alertSecondButtonReturn) { change }
    }

    private func present(_ alert: NSAlert, for group: AccountOrganization?, accepting answer: NSApplication.ModalResponse,
                         change: @escaping () throws -> OrganizationChange) {
        guard let library = panel?.explorerLibrary, !library.offline,
              let window, window.attachedSheet == nil else { return }
        let detail = alert.informativeText
        // AppKit keeps attachedSheet set until the completion handler returns.
        Task { @MainActor [weak self, weak library] in
            while let self, let library, window.isVisible, window.attachedSheet == nil,
                  panel?.explorerLibrary === library, panel?.mode == .organizations, group == nil || selected == group {
                let response = await alert.beginSheetModal(for: window)
                guard response == answer, panel?.explorerLibrary === library, !library.offline,
                      panel?.mode == .organizations, group == nil || selected == group else { return }
                do {
                    let action = try change()
                    panel?.onExplorerAction?(.manage(action))
                    return
                } catch {
                    alert.informativeText = error.localizedDescription + "\n\n" + detail
                    (alert.accessoryView as? NSTextField)?.selectText(nil)
                }
            }
        }
    }
}
