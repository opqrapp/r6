import AppKit

@MainActor
func waitForShortcutSheet(_ owner: WorkspaceWindow, attached: Bool) async throws {
    let window = owner.window!
    try await eventuallyShared(attached ? "단축키 시트 열기" : "단축키 시트 닫기") {
        // The checks run a main run loop without NSApplication.run().
        if let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        if attached {
            guard let sheet = owner.shortcutEditor else { return false }
            return window.attachedSheet === sheet && sheet.sheetParent === window && sheet.isKeyWindow
        }
        guard owner.shortcutEditor == nil, window.attachedSheet == nil else { return false }
        // Without NSApplication.run(), the main window can be left without a key window.
        // Do not change the restored first responder or take focus from another window.
        if NSApp.isActive, window.isMainWindow, NSApp.keyWindow == nil { window.makeKey() }
        return window.isKeyWindow
    }
}

extension NSWindow {
    func shortcutKey(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: windowNumber, context: nil, characters: text,
                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
}

@MainActor
func checkShortcutSettings(_ owner: WorkspaceWindow, center: DesktopCommandCenter) async throws {
    let window = owner.window!
    let binding = CommandShortcut(first: CommandStroke("j"), second: CommandStroke("s"))
    let id = CompletedRowsCommands.toggle.id
    let editor = owner.editor!
    let selection = editor.selectedRange()
    owner.openKeyboardShortcuts(using: center)
    try await waitForShortcutSheet(owner, attached: true)
    let page = owner.shortcutEditor!
    let escape = page.shortcutKey(53, "\u{1b}")
    let enter = page.shortcutKey(36, "\r")
    let prefix = page.shortcutKey(38, "j", .command)
    let second = page.shortcutKey(1, "s", .command)
    let panel = page.settings
    let table = panel.table
    let bar = panel.toolbar
    let input = bar.search.currentEditor() as! NSTextView
    let copy = page.shortcutKey(8, "c", .command)
    precondition(panel.subviews.compactMap { ($0 as? NSButton)?.title } == ["닫기"])
    precondition(page.firstResponder === input && !owner.canShowCommandPalette)
    precondition(!page.handle(copy))
    precondition(!page.handle(window.shortcutKey(13, "w", .command)))
    owner.openKeyboardShortcuts(using: center, commandID: id)
    precondition(owner.shortcutEditor === page && window.sheets.count == 1)
    precondition(bar.query.isEmpty && !center.perform("pane.splitRight", in: owner))
    input.insertText("댓글", replacementRange: input.selectedRange())
    let comment = table.items.first { $0.id == CommentCommands.add.id }!
    let here = NSRange(location: NSNotFound, length: 0)
    input.setMarkedText("추", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(!bar.control(bar.search, textView: input, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    precondition(!page.handle(escape) && input.hasMarkedText())
    panel.edit(comment)
    page.requestClose()
    precondition(page.firstResponder === input && input.hasMarkedText() && panel.bindingEditor == nil)
    input.insertText(" 추가", replacementRange: input.markedRange())
    precondition(page.handle(escape) && bar.query.isEmpty && window.attachedSheet === page)

    precondition(page.handle(page.shortcutKey(40, "k", [.command, .option])) && bar.recording)
    precondition(page.handle(copy))
    precondition(bar.query == "\"cmd+c\"" && table.items.count == 1)
    precondition(page.handle(escape) && !bar.recording)
    table.focusSelection()
    let fixed = table.selected!
    let menu = table.menu(for: fixed)
    precondition(!center.isConfigurable(fixed.id) && menu.item(withTitle: "단축키 제거") == nil)
    precondition(menu.item(withTitle: "복사") == nil && page.handle(copy))
    precondition(menu.item(withTitle: "명령 ID 복사") != nil && menu.item(withTitle: "명령 제목 복사") != nil)
    let cell = ShortcutEditCell()
    cell.show(fixed, in: table)
    cell.showButtons(true)
    precondition(cell.button.isHidden && cell.addButton.isHidden)
    cell.show(comment, in: table)
    cell.showButtons(true)
    precondition(!cell.button.isHidden && !cell.addButton.isHidden)
    cell.showButtons(false)
    precondition(cell.button.isHidden && cell.addButton.isHidden)
    precondition(page.handle(enter) && panel.bindingEditor == nil)
    precondition(page.handle(page.shortcutKey(36, "\r", .shift)) && panel.bindingEditor == nil)
    precondition(page.handle(page.shortcutKey(3, "f", .command)) && page.firstResponder === input)

    bar.filter("@command:" + id)
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(page.firstResponder === table.list && table.selectedID == id)
    precondition(page.handle(enter))
    let conflict = panel.bindingEditor!
    precondition(table.isHiddenOrHasHiddenAncestor && page.firstResponder === conflict.recorder)
    precondition(page.handle(page.shortcutKey(13, "w", .command)) && conflict.proposed == CommandShortcut("w"))
    precondition(page.handle(escape) && conflict.proposed == nil && panel.bindingEditor === conflict)
    precondition(page.handle(second) && page.handle(enter))
    precondition(!center.isCustomized(id) && conflict.message.textColor == .systemRed && !conflict.existing.isHidden)
    conflict.existing.performClick(nil)
    precondition(panel.bindingEditor == nil && bar.query == "\"cmd+s\"" && table.selected?.shortcut == CommandShortcut("s"))

    bar.filter("@command:" + id)
    table.perform(.edit, on: table.items[0])
    precondition(page.handle(prefix) && page.handle(escape) && panel.bindingEditor?.proposed == nil)
    precondition(page.handle(escape) && panel.bindingEditor == nil && page.firstResponder === table.list)
    precondition(!table.isHiddenOrHasHiddenAncestor && bar.query == "@command:" + id)
    precondition(page.handle(page.shortcutKey(49, " ")) && page.handle(prefix) && page.handle(second))
    precondition(panel.bindingEditor?.proposed == binding && !center.isCustomized(id))
    precondition(page.handle(enter) && panel.bindingEditor == nil && table.selected?.shortcut == binding)
    table.perform(.showSame, on: table.selected!)
    precondition(bar.query == "\"cmd+j cmd+s\"" && table.items.count == 1)
    bar.filter("@source:user")
    precondition(table.items.contains { $0.id == id })
    bar.filter("@command:" + id)
    table.focusSelection()
    precondition(page.handle(page.shortcutKey(51, "\u{7f}", .command)) && table.selected?.shortcut == nil)
    cell.show(table.selected!, in: table)
    cell.showButtons(true)
    precondition(!cell.button.isHidden && cell.addButton.isHidden)
    table.perform(.edit, on: table.selected!)
    precondition(page.handle(prefix) && center.setShortcut(binding, for: id) == nil)
    precondition(page.handle(enter) && panel.bindingEditor?.message.textColor == .systemRed)
    precondition(page.handle(escape) && page.handle(escape))
    precondition(table.selected == nil && page.firstResponder === bar.search.currentEditor())
    precondition(table.items.count == 1 && table.items[0].shortcut == binding)
    table.perform(.reset, on: table.items[0])
    precondition(!center.isCustomized(id))
    precondition(page.handle(page.shortcutKey(13, "w", .command)))
    try await waitForShortcutSheet(owner, attached: false)
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)

    checkShortcutChord(owner, center: center, binding: binding)
}

@MainActor
private func checkShortcutChord(_ owner: WorkspaceWindow, center: DesktopCommandCenter, binding: CommandShortcut) {
    let window = owner.window!
    let editor = owner.editor!
    let selection = editor.selectedRange()
    let id = CompletedRowsCommands.toggle.id
    let prefix = window.shortcutKey(38, "j", .command)
    let second = window.shortcutKey(1, "s", .command)
    let escape = window.shortcutKey(53, "\u{1b}")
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
