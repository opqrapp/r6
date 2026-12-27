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
func checkInvitationInput(_ view: OrganizationSidebar, window: NSWindow, group: AccountOrganization,
                          app: WorkspaceApplication) async throws {
    let tree = view.tree
    guard let branch = view.branch(for: group), view.composing == nil,
          tree.numberOfChildren(ofItem: branch) == branch.childCount else { throw SyncFailure.invalid }

    // The contextual menu and the organization’s action button share one command.
    tree.collapseItem(branch)
    let header = tree.rect(ofRow: tree.row(forItem: branch))
    let point = tree.convert(NSPoint(x: header.midX, y: header.midY), to: nil)
    guard let click = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                        eventNumber: 1, clickCount: 1, pressure: 1),
          let menu = tree.menu(for: click),
          menu.items.map(\.title) == view.menu(for: group)?.items.map(\.title) else {
        throw WorkspaceIssue("조직의 우클릭 메뉴와 작업 메뉴가 다릅니다.")
    }
    try performOrganizationAction(menu, "멤버 초대…")
    guard let start = view.composing, start.group == group, tree.isItemExpanded(branch),
          view.draft == nil, window.attachedSheet == nil else { throw SyncFailure.invalid }
    let popover = start.popover
    let row = tree.row(forItem: start)
    guard row == tree.row(forItem: branch) + 1, tree.numberOfChildren(ofItem: branch) == branch.childCount + 1,
          let cell = tree.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
          cell.textField?.stringValue == "초대 시작하기", popover.behavior == .transient, popover.isShown,
          popover.positioningRect.intersects(tree.rect(ofRow: row)),
          let popup = popover.window, popup !== window,
          let input = popover.emailField.currentEditor() as? NSTextView else {
        throw WorkspaceIssue("대상 조직의 임시 행 옆에 초대 팝오버가 열리지 않았습니다.")
    }
    input.insertText("unknown@", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard app.operation == nil, popover.emailField.accessibilityHelp()?.isEmpty == false,
          popover.emailField.stringValue == "unknown@", popover.isShown else {
        throw WorkspaceIssue("잘못된 주소를 수정할 수 없습니다.")
    }
    let address = "unknown@example.invalid"
    let message = "워크숍 초대\n함께 준비해요."
    popover.emailField.stringValue = address
    popover.messageField.string = message
    guard popup.makeFirstResponder(popover.messageField) else { throw SyncFailure.invalid }
    view.configure(reload: true)
    await branch.reading?.value
    let refreshed = tree.row(forItem: start)
    guard view.composing === start, refreshed == tree.row(forItem: branch) + 1,
          popover.isShown, popover.positioningRect.intersects(tree.rect(ofRow: refreshed)),
          popover.emailField.stringValue == address, popover.messageField.string == message else {
        throw WorkspaceIssue("조직 목록을 갱신할 때 초대 팝오버의 위치나 초안이 바뀌었습니다.")
    }

    func checkClosed(_ item: InvitationStart) throws {
        guard !item.popover.isShown, view.composing == nil, tree.row(forItem: item) == -1,
              tree.numberOfChildren(ofItem: branch) == branch.childCount, app.operation == nil else {
            throw WorkspaceIssue("팝오버를 닫은 뒤 임시 초대 행이 남았거나 초대가 전송되었습니다.")
        }
    }
    func reopen() throws -> InvitationStart {
        try performOrganizationAction(view.menu(for: group), "멤버 초대…")
        guard let item = view.composing, item.popover.isShown, item.popover.emailField.stringValue == address,
              item.popover.messageField.string == message else {
            throw WorkspaceIssue("조직 메뉴에서 초대를 다시 열었을 때 이메일과 메시지 초안이 사라졌습니다.")
        }
        return item
    }

    popover.messageField.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    try checkClosed(start)
    guard window.firstResponder === tree, tree.selectedRow == tree.row(forItem: branch), view.hasInvitationDrafts else {
        throw WorkspaceIssue("Esc로 팝오버를 닫은 뒤 원래 조직으로 돌아오지 못했습니다.")
    }
    let outside = try reopen()
    tree.deselectAll(nil)
    outside.popover.performClose(nil)
    try checkClosed(outside)
    guard tree.selectedRow == -1 else {
        throw WorkspaceIssue("팝오버가 자동으로 닫힐 때 조직 행을 다시 선택했습니다.")
    }
    let closed = try reopen()
    closed.popover.closeButton.performClick(nil)
    try checkClosed(closed)
    guard window.firstResponder === tree, tree.selectedRow == tree.row(forItem: branch),
          let panel = view.panel else { throw SyncFailure.invalid }
    let switched = try reopen()
    panel.show(.pins)
    guard !switched.popover.isShown, view.composing == nil, view.groups.isEmpty,
          tree.numberOfRows == 0 else { throw SyncFailure.invalid }
    panel.show(.organizations)
    await view.branch(for: group)?.reading?.value
    guard view.composing == nil else { throw SyncFailure.invalid }
    let editor = try reopen().popover
    guard let field = editor.emailField.currentEditor() as? NSTextView else { throw SyncFailure.invalid }
    field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard editor.window?.firstResponder === editor.sendButton, app.operation == nil, !editor.isBusy else {
        throw WorkspaceIssue("이메일 입력 직후 확인 없이 초대가 전송되었습니다.")
    }
    editor.messageField.string = String(repeating: "한", count: 241)
    editor.sendButton.performClick(nil)
    guard editor.isShown, !editor.isBusy, app.operation == nil,
          editor.window?.firstResponder === editor.messageField else { throw SyncFailure.invalid }
    editor.messageField.string = message
    editor.sendButton.performClick(nil)
    print("메뉴에서 연 초대 팝오버, 임시 행 제거, 초안 복원과 명시적 전송 확인 통과")
}
