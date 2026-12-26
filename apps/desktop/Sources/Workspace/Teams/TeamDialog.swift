import AppKit

@MainActor
enum TeamDialog {
    private static let permissions = "멤버는 이 조직에 있는 모든 워크스페이스의 문서, 첨부 파일, 댓글과 변경 이력을 볼 수 있고, 내용을 편집하고 공간을 관리할 수 있습니다. 멤버끼리 계정 이메일도 볼 수 있습니다."

    static func name() -> String? {
        entry("공동 조직 만들기", hint: "조직 이름", button: "만들기",
              detail: "새 조직에 빈 워크스페이스를 만듭니다. 개인 공간의 자료는 옮기지 않습니다. 만든 뒤 왼쪽 조직 메뉴에서 멤버를 초대하세요.",
              invalid: "슬래시와 제어 문자 없이 조직 이름을 입력하세요.", validate: AccountOrganization.isValidName)
    }

    static func code() -> String? {
        entry("초대 코드로 참여", hint: "초대 코드", button: "조직 확인",
              detail: "초대 코드를 입력하면 조직과 초대한 사람을 확인할 수 있습니다.",
              invalid: "초대 코드를 빠짐없이 붙여 넣으세요.", validate: OrganizationInvite.isValidCode)
    }

    private static func entry(_ title: String, hint: String, button: String, detail: String,
                              invalid: String, validate: (String) -> Bool) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        field.placeholderString = hint
        field.setAccessibilityLabel(hint)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        while alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if validate(value) { return value }
            alert.informativeText = invalid
            field.selectText(nil)
        }
        return nil
    }

    static func confirmInvite(_ group: AccountOrganization) -> Bool {
        let alert = NSAlert()
        alert.messageText = "‘\(group.name)’에 멤버를 초대할까요?"
        alert.informativeText = permissions + "\n\n코드를 먼저 사용하는 한 사람이 참여합니다. 초대하려는 사람에게만 전달하세요."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "일회용 코드 만들기")
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func present(_ invite: OrganizationInvite, for group: AccountOrganization) {
        let alert = NSAlert()
        alert.messageText = "‘\(group.name)’ 초대 코드"
        let time = invite.expiresAt.formatted(date: .omitted, time: .standard)
        alert.informativeText = "이 코드는 \(time)까지 한 번만 쓸 수 있습니다. 상대방은 같은 서버에서 왼쪽 조직 메뉴의 ‘초대 코드로 참여’를 선택하면 됩니다."
        let field = NSTextField(labelWithString: invite.code)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.isSelectable = true
        field.sizeToFit()
        alert.accessoryView = field
        alert.addButton(withTitle: "코드 복사")
        alert.addButton(withTitle: "닫기")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(invite.code, forType: .string)
    }

    static func confirmJoin(_ preview: OrganizationPreview) -> Bool {
        let alert = NSAlert()
        alert.messageText = "‘\(preview.name)’에 참여할까요?"
        let inviter = preview.inviterEmail.isEmpty ? "알 수 없음" : preview.inviterEmail
        alert.informativeText = "초대한 사람 · \(inviter)\n\n" + permissions + "\n개인 공간의 자료는 공유되지 않습니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "참여")
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func remove(from group: AccountOrganization, members: [CommentMember]) -> CommentMember? {
        let alert = NSAlert()
        alert.messageText = "‘\(group.name)’의 멤버 제외"
        guard !members.isEmpty else {
            alert.informativeText = "다른 멤버가 없습니다."
            alert.addButton(withTitle: "닫기")
            alert.runModal()
            return nil
        }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        picker.setAccessibilityLabel("제외할 멤버")
        for person in members {
            let label = person.email + " · " + person.userID.prefix(8)
            picker.menu?.addItem(withTitle: String(label), action: nil, keyEquivalent: "")
        }
        picker.selectItem(at: 0)
        alert.accessoryView = picker
        alert.informativeText = "제외할 멤버를 선택하세요."
        alert.addButton(withTitle: "다음")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn, members.indices.contains(picker.indexOfSelectedItem) else {
            return nil
        }
        let member = members[picker.indexOfSelectedItem]
        let confirm = NSAlert()
        confirm.messageText = "‘\(group.name)’에서 \(member.email) 님을 제외할까요?"
        confirm.informativeText = "이 조직의 모든 워크스페이스에 대한 서버 접근이 중단됩니다. 이미 기기에 저장한 사본과 기존 댓글은 남습니다."
        confirm.addButton(withTitle: "취소")
        confirm.addButton(withTitle: "멤버 제외").hasDestructiveAction = true
        return confirm.runModal() == .alertSecondButtonReturn ? member : nil
    }
}
