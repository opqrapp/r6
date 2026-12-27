import AppKit

@MainActor
enum SyncDialog {
    static func registration(profile: AccountProfile, initialName: String) -> (String, String)? {
        let alert = NSAlert()
        alert.messageText = "기존 워크스페이스 가져오기"
        let local = WorktreeProfile.current?.isSync == false
        alert.informativeText = local
            ? "원본을 보존하고 이 Mac에 새 사본을 만듭니다."
            : "원본은 그대로 두고 문서와 첨부 파일을 선택한 조직에 올립니다. 조직의 모든 멤버가 내용을 보고 편집할 수 있습니다."
        let name = NSTextField(string: initialName)
        name.font = .r6Font()
        name.placeholderString = "워크스페이스 이름"
        name.setAccessibilityLabel("이름")
        let groups = NSPopUpButton()
        groups.font = .r6Font()
        groups.setAccessibilityLabel("조직")
        for group in profile.organizations where group.role == "admin" {
            let item = NSMenuItem(title: profile.organizationTitle(group), action: nil, keyEquivalent: "")
            item.representedObject = group.id
            groups.menu?.addItem(item)
            if group.id == profile.personalOrganizationID { groups.select(item) }
        }
        let grid = NSGridView(views: [[NSTextField.r6Label("조직"), groups],
                                      [NSTextField.r6Label("이름"), name]])
        grid.column(at: 1).width = 248
        grid.rowSpacing = 10
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.window.initialFirstResponder = name
        name.selectText(nil)
        alert.addButton(withTitle: "가져오기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn,
              let selected = groups.selectedItem?.representedObject as? String else { return nil }
        return (name.stringValue, selected)
    }

    static func confirm(_ message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "워크스페이스 연결"
        alert.informativeText = message
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "연결")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
