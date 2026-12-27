import AppKit

@MainActor
func checkNewOrganizationInput(_ view: OrganizationSidebar, window: NSWindow, name: String) throws -> InlineNameEditor {
    let groups = view.groups
    let focus = window.firstResponder
    view.create.performClick(nil)
    guard let draft = view.draft, view.tree.row(forItem: draft) == 0,
          let editor = draft.editor as? InlineNameEditor, editor.isDescendant(of: view.tree),
          window.attachedSheet == nil, let input = editor.field.currentEditor() as? NSTextView else {
        throw WorkspaceIssue("조직 목록 맨 위에 이름 입력란이 열리지 않았습니다.")
    }
    input.insertText("  ", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard view.draft === draft, !editor.isBusy, !editor.confirm.isEnabled else { throw SyncFailure.invalid }
    editor.field.stringValue = "팀/금지"
    editor.submit()
    guard view.draft === draft, !editor.isBusy, editor.field.accessibilityHelp()?.isEmpty == false,
          editor.field.stringValue == "팀/금지", window.attachedSheet == nil else {
        throw WorkspaceIssue("유효하지 않은 이름은 입력란과 함께 오류를 표시해야 합니다.")
    }
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    guard view.draft == nil, view.groups == groups, window.firstResponder === focus else {
        throw WorkspaceIssue("새 조직 입력을 취소한 뒤 원래 위치로 돌아오지 못했습니다.")
    }

    view.create.performClick(nil)
    guard let field = view.draft?.editor as? InlineNameEditor else { throw SyncFailure.invalid }
    field.field.stringValue = " \(name) "
    view.create.performClick(nil)
    guard view.draft?.editor === field, field.field.stringValue == " \(name) " else {
        throw WorkspaceIssue("새 조직 만들기를 다시 요청하자 입력하던 이름이 사라졌습니다.")
    }
    return field
}

@MainActor
func checkAddMemberInput(_ view: OrganizationSidebar, window: NSWindow, group: AccountOrganization,
                         app: WorkspaceApplication) async throws {
    guard let branch = view.branch(for: group) else { throw SyncFailure.invalid }
    view.tree.collapseItem(branch)
    try performOrganizationAction(view.menu(for: group), "멤버 추가…")
    guard let draft = view.draft, view.tree.parent(forItem: draft) as? OrganizationBranch === branch,
          let editor = draft.editor as? InlineNameEditor, window.attachedSheet == nil,
          let input = editor.field.currentEditor() as? NSTextView else {
        throw WorkspaceIssue("멤버 이메일 입력란이 해당 조직 아래 열리지 않았습니다.")
    }
    input.insertText("unknown@example.invalid", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard window.firstResponder === editor.confirm, app.operation == nil, !editor.isBusy else {
        throw WorkspaceIssue("이메일 입력 직후 확인 없이 멤버가 추가되었습니다.")
    }
    editor.confirm.performClick(nil)
    await app.operation?.value
    await app.catalogRefresh?.value
    await branch.reading?.value
    guard view.draft === draft, !editor.isBusy, editor.field.accessibilityHelp()?.isEmpty == false,
          editor.field.stringValue == "unknown@example.invalid", window.attachedSheet == nil else {
        throw WorkspaceIssue("멤버 추가 실패 후 주소나 오류가 사라졌습니다.")
    }
    guard let panel = view.panel else { throw SyncFailure.invalid }
    panel.show(.pins)
    guard view.groups.isEmpty, view.tree.numberOfRows == 0 else { throw SyncFailure.invalid }
    panel.show(.organizations)
    await view.branch(for: group)?.reading?.value
    guard view.draft === draft, editor.field.stringValue == "unknown@example.invalid",
          view.tree.row(forItem: draft) >= 0 else {
        throw WorkspaceIssue("탐색기를 잠시 열자 멤버 이메일 초안이 사라졌습니다.")
    }
    editor.field.stringValue = "A@example.invalid"
    editor.confirm.performClick(nil)
}
