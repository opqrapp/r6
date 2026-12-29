import AppKit

@MainActor
func checkShortcutRuleEditor(_ owner: WorkspaceWindow, center: DesktopCommandCenter) async throws {
    let window = owner.window!
    let editor = owner.editor!
    let selection = editor.selectedRange()
    let original = center.editorCommands
    let id = CompletedRowsCommands.toggle.id
    let condition = "editorTextFocus && editorHasSelection"
    precondition(owner.shortcutContext["editorTextFocus"] == "true")
    precondition(owner.shortcutContext["editorHasSelection"] == "true")
    owner.openKeyboardShortcuts(using: center, commandID: id)
    try await waitForShortcutSheet(owner, attached: true)
    let page = owner.shortcutEditor!
    let body = page.settings
    let table = body.table
    let enter = page.shortcutKey(36, "\r")
    let escape = page.shortcutKey(53, "\u{1b}")
    precondition(page.firstResponder === table.list && table.selectedID == id)
    precondition(page.handle(enter) && page.handle(page.shortcutKey(38, "j", .command)))
    let recording = body.bindingEditor!
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: page)
    precondition(recording.proposed == CommandShortcut("j") && !recording.resumeButton.isHidden)
    precondition(!recording.saveButton.isEnabled && center.editorCommands == original)
    recording.resumeButton.performClick(nil)
    precondition(page.firstResponder === recording.recorder && recording.saveButton.isEnabled)
    precondition(page.handle(enter))
    let first = table.selected!
    precondition(first.id == id && first.shortcut == CommandShortcut("j"))
    let add = table.menu(for: first).item(withTitle: "단축키 추가…")
    precondition(add?.keyEquivalent == "\r" && add?.keyEquivalentModifierMask == .shift)
    precondition(page.handle(page.shortcutKey(36, "\r", .shift)) && body.bindingEditor != nil)
    precondition(page.handle(page.shortcutKey(38, "j", [.command, .option])))
    precondition(page.handle(page.shortcutKey(48, "\t", .shift)))
    let input = body.bindingEditor!.condition.currentEditor() as! NSTextView
    input.insertText("sideBarFocus", replacementRange: input.selectedRange())
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(body.bindingEditor == nil && table.items.count == 2 && table.selected?.when == "sideBarFocus")
    let extra = table.selected!
    precondition(page.handle(enter) && page.handle(escape))
    precondition(body.bindingEditor == nil && table.selected == extra && page.firstResponder === table.list)
    table.perform(.changeWhen, on: first)
    let field = table.whenCell!.field.currentEditor() as! NSTextView
    field.insertText("editorTextFocus &&", replacementRange: field.selectedRange())
    field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(table.editingWhen && table.whenCell?.message.isHidden == false && table.items.contains(first))
    field.selectAll(nil)
    field.insertText(condition, replacementRange: field.selectedRange())
    field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(!table.editingWhen && table.selected?.when == condition)
    table.perform(.remove, on: extra)
    precondition(table.items.count == 1 && table.items[0].when == condition)
    page.requestClose()
    try await waitForShortcutSheet(owner, attached: false)
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)

    let alias = window.shortcutKey(38, "j", .command)
    let hides = editor.hidesCompletedRows
    let chord = owner.commandChord
    precondition(chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows != hides)
    editor.setSelectedRange(selection)
    precondition(chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows == hides)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    precondition(!chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows == hides)
    editor.setSelectedRange(selection)

    precondition(center.resetShortcut(for: id) == nil && center.editorCommands == original)
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)
}
