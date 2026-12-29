import AppKit

@MainActor
func checkShortcutRuleEditor(_ owner: WorkspaceWindow, center: DesktopCommandCenter) {
    let window = owner.window!
    let editor = owner.editor!
    let selection = editor.selectedRange()
    let original = center.keybindingsJSON
    let id = CompletedRowsCommands.toggle.id
    let condition = "editorTextFocus && editorHasSelection"
    func key(_ code: UInt16, _ character: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: character,
                         charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }
    let enter = key(36, "\r")
    let save = key(1, "s", .command)
    let alias = key(38, "j", .command)
    let escape = key(53, "\u{1b}")
    precondition(owner.shortcutContext["editorTextFocus"] == "true")
    precondition(owner.shortcutContext["editorHasSelection"] == "true")
    owner.openKeyboardShortcuts(using: center, commandID: id)
    let page = owner.shortcutEditor!
    let body = page.settings
    let table = body.table
    precondition(page.handle(enter) && page.handle(alias) && page.handle(enter))
    let first = table.selected!
    precondition(first.id == id && first.shortcut == CommandShortcut("j"))
    let add = table.menu(for: first).item(withTitle: "단축키 추가…")
    precondition(add?.keyEquivalent == "\r" && add?.keyEquivalentModifierMask == .shift)
    precondition(page.handle(key(36, "\r", .shift)) && body.overlay != nil)
    precondition(page.handle(key(38, "j", [.command, .option])))
    precondition(page.handle(key(48, "\t", .shift)))
    let input = body.overlay!.condition.currentEditor() as! NSTextView
    input.insertText("sideBarFocus", replacementRange: input.selectedRange())
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(body.overlay == nil && table.items.count == 2 && table.selected?.when == "sideBarFocus")
    let extra = table.selected!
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
    let updated = center.keybindingsJSON

    body.jsonButton.performClick(nil)
    let json = body.jsonEditor!
    precondition(window.firstResponder === json.input && json.input.string == updated)
    json.input.string = "["
    precondition(page.handle(save) && json.hasChanges && center.keybindingsJSON == updated)
    precondition(json.message.textColor == .systemRed && json.input.string == "[")
    precondition(!owner.prepareToClose() && json.confirmingClose)
    precondition(page.handle(escape) && !json.confirmingClose)
    json.input.string = "// 주석 보존\n" + updated
    precondition(page.handle(save) && !json.hasChanges && center.keybindingsJSON == json.input.string)
    precondition(page.handle(escape) && body.jsonEditor == nil && table.items.count == 1)
    page.close()
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)

    let hides = editor.hidesCompletedRows
    let chord = owner.commandChord
    precondition(chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows != hides)
    editor.setSelectedRange(selection)
    precondition(chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows == hides)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    precondition(!chord.handle(alias, in: owner, using: center) && editor.hidesCompletedRows == hides)
    editor.setSelectedRange(selection)

    owner.openKeyboardShortcuts(using: center)
    let settings = owner.shortcutEditor!.settings
    settings.openJSON()
    let stale = settings.jsonEditor!
    stale.input.string = "[]"
    precondition(center.replaceKeybindingsJSON(original, expected: center.keybindingsJSON) == nil)
    stale.save()
    precondition(stale.hasChanges && stale.message.textColor == .systemRed && center.keybindingsJSON == original)
    stale.requestClose()
    stale.discard.performClick(nil)
    precondition(settings.jsonEditor == nil)
    owner.shortcutEditor?.close()
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)
}
