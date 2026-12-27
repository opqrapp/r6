import AppKit

enum OrganizationChange {
    case create(String)
    case invite(String, message: String = "", to: AccountOrganization)
    case resend(OrganizationInvitation, in: AccountOrganization)
    case cancel(OrganizationInvitation, in: AccountOrganization)
    case accept(OrganizationInvitation)
    case decline(OrganizationInvitation)
    case remove(OrganizationMember, from: AccountOrganization)
    case leave(AccountOrganization)
    case delete(AccountOrganization)
    case agent(OrganizationAgentChange, in: AccountOrganization)
}

extension OrganizationSidebar {
    // A menu or sheet may outlive the row or account that opened it.
    struct Target {
        weak var library: WorkspaceLibrary?
        let group: AccountOrganization
        let member: OrganizationMember?
        let agent: OrganizationAgent?
        var invitation: OrganizationInvitation?
    }

    func isCurrent(_ target: Target?) -> Bool {
        guard panel?.controller?.isPanelVisible(.organizations) == true else { return false }
        guard let target else { return create.isEnabled }
        guard let library = target.library, panel?.explorerLibrary === library,
              canChange(target.group) else { return false }
        if let invitation = target.invitation {
            return canManage(target.group) && branch(for: target.group)?.pending.contains {
                $0.invitation == invitation
            } == true
        }
        if let agent = target.agent {
            return canManage(target.group) && branch(for: target.group)?.agents.contains(where: {
                $0.id == agent.id && $0.revision == agent.revision
            }) == true
        }
        guard let member = target.member else { return true }
        return canManage(target.group) && member.role == "member" && member.userID != library.api.userID
            && members(in: target.group).contains(member)
    }

    func menu(for group: AccountOrganization, member: OrganizationMember? = nil,
              agent: OrganizationAgent? = nil, invitation: OrganizationInvitation? = nil) -> NSMenu? {
        let target = Target(library: panel?.explorerLibrary, group: group, member: member,
                            agent: agent, invitation: invitation)
        guard isCurrent(target) else { return nil }
        let menu = NSMenu.r6Menu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
            item.representedObject = target
        }
        if let invitation {
            let expiry = Date(timeIntervalSince1970: TimeInterval(invitation.expiresAt))
            menu.addItem(.sectionHeader(title: expiry.formatted(date: .abbreviated, time: .shortened) + " 만료"))
            if invitation.mailStatus == "disabled" || invitation.mailStatus == "failed" {
                add("초대 안내 복사", "doc.on.doc", #selector(copyInvitation(_:)))
            }
            add("초대 메일 다시 보내기", "paperplane", #selector(resendInvitation(_:)))
            add("초대 취소…", "xmark.circle", #selector(confirmCancellation(_:)))
        } else if member != nil {
            add("내보내기…", "person.badge.minus", #selector(confirmRemoval(_:)))
        } else if agent != nil {
            add("에이전트 설정…", "slider.horizontal.3", #selector(editAgent(_:)))
            add("비공개 테스트…", "bubble.left", #selector(testAgent(_:)))
            add("에이전트 삭제…", "trash", #selector(removeAgent(_:)))
        } else if canManage(group) {
            add("멤버 초대…", "person.badge.plus", #selector(invitePerson(_:)))
            add("에이전트 추가…", "sparkles", #selector(editAgent(_:)))
            add("조직 삭제…", "trash", #selector(confirmExit(_:)))
        } else if group.role == "member" {
            add("조직 나가기…", "rectangle.portrait.and.arrow.right", #selector(confirmExit(_:)))
        } else {
            return nil
        }
        return menu
    }

    @objc func createGroup() {
        guard isCurrent(nil) else { return }
        let field = InlineNameEditor(placeholder: "조직 이름", symbol: "building.2",
                                     detail: "새 조직의 관리자가 됩니다.")
        beginEdit(field, target: nil)
    }

    @objc private func invitePerson(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target), canManage(target.group) else { return }
        startInvitation(in: target.group)
    }

    @objc private func copyInvitation(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, let invitation = target.invitation,
              isCurrent(target) else { return }
        let text = invitation.guidance
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(text, forType: .string) { NSSound.beep() }
    }

    @objc private func resendInvitation(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, let invitation = target.invitation,
              isCurrent(target) else { return }
        panel?.onExplorerAction?(.manage(.resend(invitation, in: target.group)))
    }

    @objc private func confirmCancellation(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, let invitation = target.invitation,
              isCurrent(target) else { return }
        confirm("‘\(title(for: target.group))’의 초대를 취소할까요?",
                "\(invitation.email) 계정은 이 초대로 참여할 수 없게 됩니다.",
                button: "초대 취소", target: target, change: .cancel(invitation, in: target.group))
    }

    @objc private func editAgent(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target), canManage(target.group) else { return }
        let form = OrganizationAgentForm(group: title(for: target.group), agent: target.agent)
        beginEdit(form, target: target)
    }

    @objc private func testAgent(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target),
              let agent = target.agent, let window, window.attachedSheet == nil else { return }
        OrganizationAgentTest(agent: agent).present(in: window) { [weak self] text in
            guard self?.isCurrent(target) == true, let library = target.library else {
                throw WorkspaceIssue("조직이나 설정이 바뀌었습니다. 에이전트 목록을 새로 고쳐 주세요.")
            }
            let answer = try await library.api.testAgent(agent, in: target.group, text: text)
            guard self?.isCurrent(target) == true else { throw CancellationError() }
            return answer
        }
    }

    @objc private func removeAgent(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target), let agent = target.agent else { return }
        confirm("‘\(agent.name)’ 에이전트를 삭제할까요?",
                "‘\(title(for: target.group))’에서 이 에이전트를 더 이상 호출할 수 없습니다. 이미 작성한 답글은 남습니다.",
                button: "에이전트 삭제", target: target, change: .agent(.delete(agent), in: target.group))
    }

    @objc private func confirmRemoval(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target),
              let person = target.member else { return }
        let group = target.group
        let label = person.accountLabel(in: members(in: group))
        confirm("‘\(title(for: group))’에서 멤버를 내보낼까요?",
                "\(label) 계정은 이 조직의 자료에 접근할 수 없게 됩니다. 이미 받은 사본은 기기에 남을 수 있습니다.",
                button: "내보내기", target: target, change: .remove(person, from: group))
    }

    @objc private func confirmExit(_ item: NSMenuItem) {
        guard let target = item.representedObject as? Target, isCurrent(target), let library = target.library else { return }
        let group = target.group
        let name = title(for: group)
        if group.role == "member" {
            confirm("‘\(name)’ 조직에서 나갈까요?",
                    "이 조직의 자료에 접근할 수 없게 됩니다. 미전송 편집은 이 Mac에 남습니다. 다시 참여하려면 관리자가 초대해야 합니다.",
                    button: "나가기", target: target, change: .leave(group))
            return
        }
        guard canManage(group) else { return }
        let spaces = library.choices.filter { $0.organizationID == group.id }
        if spaces.contains(where: { $0.remote != nil || $0.copy?.remoteID != nil }) {
            let alert = NSAlert()
            alert.messageText = "‘\(name)’에 남은 항목이 있어 조직을 삭제할 수 없습니다."
            alert.informativeText = "동기화를 마친 뒤 탐색기에서 이 조직의 항목을 모두 휴지통으로 옮기세요."
            alert.addButton(withTitle: "확인")
            if let window { alert.beginSheetModal(for: window) }
            return
        }
        var detail = "모든 멤버가 조직에서 제외됩니다. 조직과 휴지통의 자료는 앱에서 복원할 수 없습니다."
        if !spaces.isEmpty {
            detail += "\n\n등록 대기 중인 사본은 이 Mac에 남지만 이 조직에 다시 등록할 수 없습니다."
        }
        confirm("‘\(name)’ 조직을 삭제할까요?", detail, button: "조직 삭제", target: target, change: .delete(group))
    }

    private func confirm(_ title: String, _ detail: String, button: String, target: Target, change: OrganizationChange) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: button).hasDestructiveAction = true
        guard let window, window.attachedSheet == nil else { return }
        Task { @MainActor [weak self] in
            guard window.isVisible, window.attachedSheet == nil, self?.isCurrent(target) == true,
                  await alert.beginSheetModal(for: window) == .alertSecondButtonReturn,
                  let self, isCurrent(target) else { return }
            panel?.onExplorerAction?(.manage(change))
        }
    }
}

extension OrganizationInvitation {
    var guidance: String {
        let note = message.map { "\n\n" + $0 } ?? ""
        let link = InvitationLink()
        let server = link.server.map { " \($0.title) 서버" } ?? " 개발 환경"
        return """
        \(AppChannel.productName)\(server)의 ‘\(organizationName)’ 조직에 초대합니다.\(note)

        \(email) 계정으로 Google 로그인 후 조직 관리에서 ‘참여’를 눌러 주세요.
        \(link.string)
        """
    }
}
