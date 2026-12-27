import AppKit

@MainActor
func checkSidebarEditing() {
    let sidebar = WorkspaceSidebar(name: "작업")
    let window = NSWindow(contentRect: sidebar.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = sidebar
    window.orderFront(nil)
    defer { window.close() }
    let tree = sidebar.tree
    let folder = WorkspaceEntry(id: "folder", parent: nil, name: "안건", kind: .folder)
    let file = WorkspaceEntry(id: "file", parent: folder.id, name: "초안.pdf", kind: .file)
    let existing = WorkspaceEntry(id: "memo", parent: nil, name: "회의", kind: .document)
    let entries = [folder, existing, file]
    sidebar.reload(entries, currentID: existing.id, selectID: existing.id)
    sidebar.layoutSubtreeIfNeeded()
    window.makeFirstResponder(tree)
    let editor = InlineNameEditor(placeholder: "문서 이름")
    sidebar.editEntry(in: nil, parent: folder.id, replacing: nil, editor: editor)
    precondition(tree.numberOfRows == 4 && tree.row(for: editor) == 1 && sidebar.selection == existing)
    precondition(tree.level(forRow: 1) == 1 && sidebar.active.items.count == 3)
    precondition(editor.field.currentEditor() === window.firstResponder)
    editor.field.currentEditor()?.insertText("안건 메모")
    sidebar.reload(entries, currentID: existing.id, selectID: nil)
    precondition(editor.field.currentEditor() === window.firstResponder && editor.field.stringValue == "안건 메모")
    window.makeFirstResponder(tree)
    sidebar.editEntry(in: nil, parent: nil, replacing: nil, editor: InlineNameEditor(placeholder: "폴더 이름"))
    precondition(sidebar.editing === editor && tree.row(for: editor) == 1)
    editor.cancel()
    precondition(sidebar.editing == nil && tree.numberOfRows == 3 && sidebar.selection == existing)
    precondition(window.firstResponder === tree)

    let rename = InlineNameEditor(placeholder: "파일 이름", value: file.name)
    sidebar.editEntry(in: nil, parent: folder.id, replacing: file, editor: rename)
    precondition(tree.numberOfRows == 3 && tree.row(for: rename) == 1)
    precondition(rename.field.currentEditor()?.selectedRange.length == file.name.utf16.count)
    let frame = tree.rect(ofRow: 1)
    let message = "같은 이름이 있습니다."
    window.makeFirstResponder(tree)
    rename.showError(message)
    guard let popover = rename.errorPopover, popover.isShown else { preconditionFailure("이름 오류 팝오버 누락") }
    let shortHeight = popover.contentSize.height
    precondition(tree.rect(ofRow: 1) == frame && sidebar.active.items[file.id]?.entry == file)
    precondition(rename.field.accessibilityHelp() == message && popover.actionButton.title == "이름 수정")
    popover.actionButton.performClick(nil)
    guard let input = rename.field.currentEditor() as? NSTextView else { preconditionFailure("이름 수정 포커스 누락") }
    precondition(!popover.isShown && input.selectedRange().length == file.name.utf16.count)
    let nameSelection = input.selectedRange()
    rename.showError(message)
    precondition(popover.isShown && window.firstResponder === input)
    precondition(input.selectedRange() == nameSelection)
    let here = NSRange(location: NSNotFound, length: 0)
    input.insertText("작업내", replacementRange: here)
    precondition(!popover.isShown && rename.field.accessibilityHelp() == nil)
    input.setMarkedText("역", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
        precondition(!rename.control(rename.field, textView: input, doCommandBy: selector))
    }
    precondition(input.hasMarkedText() && sidebar.editing === rename)
    input.unmarkText()
    let caret = input.selectedRange()
    rename.showError("같은 위치에 이 이름을 쓰는 항목이 있습니다. 다른 이름을 입력하거나 현재 이름을 수정해 주세요.")
    precondition(popover.isShown && popover.contentSize.height > shortHeight && input.string == "작업내역")
    precondition(window.firstResponder === input && input.selectedRange() == caret)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!popover.isShown && sidebar.editing == nil)
    precondition(sidebar.selection == existing && tree.rect(ofRow: 1).height == SidebarLayout.rowHeight)
    sidebar.reload([], currentID: nil, selectID: nil)
    let first = InlineNameEditor(placeholder: "폴더 이름")
    sidebar.editEntry(in: nil, parent: nil, replacing: nil, editor: first)
    precondition(tree.numberOfRows == 1 && tree.row(for: first) == 0 && sidebar.active.items.isEmpty)
    first.cancel()
    precondition(tree.numberOfRows == 0)
    print("인라인 행의 위치, 초안과 선택 유지, 파일 이름 오류, 빈 탐색기 취소 통과")
}

@MainActor
func checkInlineWorkspaceMenus(_ panel: NavigationSidebar, choice: WorkspaceChoice, library: WorkspaceLibrary) throws {
    let window = NSWindow(contentRect: panel.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = panel
    window.orderFront(nil)
    defer { window.close() }
    panel.layoutSubtreeIfNeeded()
    let sidebar = panel.tree
    let tree = sidebar.tree
    let originalCount = tree.numberOfRows
    var requests = [String]()
    var complete: ((Error?) -> Void)?
    panel.onInlineAction = { action, completion in
        guard case .create(let name, let group) = action, group == choice.organizationID else { preconditionFailure() }
        requests.append(name)
        complete = completion
    }
    defer { panel.onInlineAction = nil }
    let menu = panel.organizationMenu(for: choice.organizationID)
    menu.performActionForItem(at: 0)
    guard let editor = sidebar.editing else { throw WorkspaceIssue("워크스페이스 이름 입력란 누락") }
    let row = tree.row(for: editor)
    precondition(tree.numberOfRows == originalCount + 1 && row > 0 && tree.level(forRow: row) == 1)
    precondition(tree.rect(ofRow: row).height > 28 && editor.field.currentEditor() === window.firstResponder)
    editor.field.stringValue = choice.name
    editor.submit()
    precondition(requests.isEmpty && sidebar.editing === editor && editor.field.stringValue == choice.name)
    editor.field.stringValue = "  새 공간  "
    editor.submit()
    editor.submit()
    editor.cancel()
    precondition(editor.isBusy && requests == ["새 공간"] && sidebar.editing === editor)
    complete?(SyncFailure.temporary)
    precondition(!editor.isBusy && editor.field.stringValue == "  새 공간  ")
    guard let retry = editor.errorPopover, retry.isShown, retry.actionButton.title == "다시 시도" else {
        throw WorkspaceIssue("연결 실패 후 재시도 버튼 누락")
    }
    retry.actionButton.performClick(nil)
    precondition(!retry.isShown && editor.isBusy && requests == ["새 공간", "새 공간"])
    complete?(nil)
    precondition(requests.count == 2 && sidebar.editing == nil && tree.numberOfRows == originalCount)

    // The item is still displayed, but the refreshed library no longer grants rename access.
    panel.workspaceMenu(for: choice).performActionForItem(at: 1)
    guard let rename = sidebar.editing else { throw WorkspaceIssue("워크스페이스 이름 변경 입력란 누락") }
    precondition(tree.numberOfRows == originalCount && tree.row(for: rename) == tree.row(forItem: sidebar.active))
    precondition(rename.field.stringValue == choice.name && library.available.isEmpty)
    rename.field.stringValue = "다른 공간"
    rename.submit()
    precondition(sidebar.editing === rename && !rename.isBusy && requests.count == 2)
    rename.cancel()
    precondition(tree.numberOfRows == originalCount && sidebar.editing == nil)
    print("조직 내 워크스페이스 이름 중복·권한 변경 거부, 실패 후 재시도, 중복 전송 차단 통과")
}
