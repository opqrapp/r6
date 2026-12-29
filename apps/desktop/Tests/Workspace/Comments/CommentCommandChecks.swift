import AppKit

@MainActor
func checkAddCommentCommand(_ owner: WorkspaceWindow, menuItem: NSMenuItem, selection: NSRange) throws {
    let editor = owner.editor!
    let window = owner.window!
    let ui = owner.commentUI
    let rect = editor.firstRect(forCharacterRange: selection, actualRange: nil)
    let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 1, clickCount: 1, pressure: 1)!
    guard let item = editor.menu(for: click)?.item(withTitle: "댓글 추가") else {
        throw WorkspaceIssue("선택한 본문에 댓글 추가 메뉴가 없습니다.")
    }
    precondition(item.target === owner && item.action == menuItem.action)
    precondition(item.identifier == menuItem.identifier && item.keyEquivalent == "m")
    precondition(item.keyEquivalentModifierMask == [.shift, .command])

    // The menu can comment on a row, but the previous selection's button must be stale.
    editor.setSelectedRange(NSRange(location: selection.location, length: 0))
    precondition(owner.validateMenuItem(menuItem) && ui.anchor?.withoutSelection == true)
    precondition(ui.shortcut.bar.onAction?(.comment) == false && ui.panel.isHidden)
    editor.setSelectedRange(selection)
    ui.shortcut.reposition()
}
