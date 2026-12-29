import AppKit

@MainActor
func checkShortcutSettings(_ owner: WorkspaceWindow, center: DesktopCommandCenter) {
    let window = owner.window!
    func event(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: text,
                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
    let escape = event(53, "\u{1b}")
    let enter = event(36, "\r")
    let prefix = event(38, "j", .command)
    let second = event(1, "s", .command)
    let binding = CommandShortcut(first: CommandStroke("j"), second: CommandStroke("s"))
    let id = CompletedRowsCommands.toggle.id
    let editor = owner.editor!
    let selection = editor.selectedRange()
    owner.openKeyboardShortcuts(using: center)
    let page = owner.shortcutEditor!
    let panel = page.settings
    let table = panel.table
    let bar = panel.toolbar
    let input = bar.search.currentEditor() as! NSTextView
    precondition(window.firstResponder === input && !owner.canShowCommandPalette)
    input.insertText("댓글", replacementRange: input.selectedRange())
    let comment = table.items.first { $0.id == CommentCommands.add.id }!
    let here = NSRange(location: NSNotFound, length: 0)
    input.setMarkedText("추", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(!bar.control(bar.search, textView: input, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    panel.edit(comment)
    precondition(window.firstResponder === input && panel.overlay == nil)
    input.insertText(" 추가", replacementRange: input.markedRange())

    precondition(page.handle(event(40, "k", [.command, .option])) && bar.recording)
    precondition(page.handle(event(8, "c", .command)))
    precondition(bar.query == "\"cmd+c\"" && table.items.count == 1)
    precondition(page.handle(escape) && !bar.recording)
    table.focusSelection()
    let fixed = table.selected!
    precondition(!center.isConfigurable(fixed.id) && table.menu(for: fixed).item(withTitle: "단축키 제거") == nil)
    let cell = ShortcutEditCell()
    cell.show(fixed, in: table)
    cell.showButtons(true)
    precondition(cell.button.isHidden && cell.addButton.isHidden)
    cell.show(comment, in: table)
    cell.showButtons(true)
    precondition(!cell.button.isHidden && !cell.addButton.isHidden)
    cell.showButtons(false)
    precondition(cell.button.isHidden && cell.addButton.isHidden)
    precondition(page.handle(enter) && panel.overlay == nil)
    precondition(page.handle(event(36, "\r", .shift)) && panel.overlay == nil)
    precondition(page.handle(event(3, "f", .command)) && window.firstResponder === input)

    bar.filter("@command:" + id)
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(window.firstResponder === table.list && table.selectedID == id)
    precondition(page.handle(enter))
    let conflict = panel.overlay!
    precondition(page.handle(second) && page.handle(enter))
    precondition(!center.isCustomized(id) && conflict.message.textColor == .systemRed && !conflict.existing.isHidden)
    conflict.existing.performClick(nil)
    precondition(panel.overlay == nil && bar.query == "\"cmd+s\"" && table.selected?.shortcut == CommandShortcut("s"))

    bar.filter("@command:" + id)
    table.perform(.edit, on: table.items[0])
    precondition(page.handle(prefix) && page.handle(escape) && panel.overlay?.proposed == nil)
    precondition(page.handle(escape) && panel.overlay == nil && window.firstResponder === table.list)
    precondition(page.handle(event(49, " ")) && page.handle(prefix) && page.handle(second))
    precondition(panel.overlay?.proposed == binding && !center.isCustomized(id))
    precondition(page.handle(enter) && panel.overlay == nil && table.selected?.shortcut == binding)
    table.perform(.showSame, on: table.selected!)
    precondition(bar.query == "\"cmd+j cmd+s\"" && table.items.count == 1)
    bar.filter("@source:user")
    precondition(table.items.contains { $0.id == id })
    bar.filter("@command:" + id)
    table.focusSelection()
    precondition(page.handle(event(51, "\u{7f}", .command)) && table.selected?.shortcut == nil)
    cell.show(table.selected!, in: table)
    cell.showButtons(true)
    precondition(!cell.button.isHidden && cell.addButton.isHidden)
    table.perform(.edit, on: table.selected!)
    precondition(page.handle(prefix) && center.setShortcut(binding, for: id) == nil)
    precondition(page.handle(enter) && panel.overlay?.message.textColor == .systemRed)
    precondition(page.handle(escape) && page.handle(escape))
    precondition(table.selected?.shortcut == binding)
    table.perform(.reset, on: table.selected!)
    precondition(!center.isCustomized(id))
    page.close()
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)

    let chord = owner.commandChord
    func send(_ key: NSEvent) -> Bool { chord.handle(key, in: owner, using: center) }
    let original = editor.hidesCompletedRows
    precondition(center.setShortcut(binding, for: id) == nil)
    precondition(send(prefix) && chord.isWaiting && editor.hidesCompletedRows == original)
    precondition(send(escape) && !chord.isWaiting)
    precondition(!send(second) && editor.hidesCompletedRows == original)
    precondition(send(prefix))
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    precondition(send(second) && editor.hidesCompletedRows == original)
    editor.setSelectedRange(selection)
    precondition(send(prefix) && send(second) && editor.hidesCompletedRows != original)
    precondition(send(prefix) && send(second) && editor.hidesCompletedRows == original)
    precondition(center.resetShortcut(for: id) == nil && !send(prefix))
    editor.setSelectedRange(selection)
    print("키 기록과 검색, 충돌 이동, 저장·취소·복원과 두 단계 단축키 검사 통과")
}
