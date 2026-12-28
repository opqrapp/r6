import AppKit

@MainActor
func checkInputReplacementSettings(_ settings: SettingsSidebar) {
    let saved = AppSettings.inputReplacements
    defer { AppSettings.inputReplacements = saved }
    AppSettings.inputReplacements = InputReplacements()
    func open() -> InputReplacementSettings {
        settings.replacements.performClick(nil)
        precondition(settings.replacements.expanded && settings.popover.isShown)
        let detail = settings.popover.contentViewController as! SettingsDetail
        return detail.body as! InputReplacementSettings
    }

    let body = open()
    precondition(body.toggle.state == .on && body.rows.count == InputReplacements.defaults.count)
    precondition(!body.rows[0].from.isEditable && body.rows[0].remove.isHidden)
    body.toggle.performClick(nil)
    body.rows[0].toggle.performClick(nil)
    body.rows[1].to.stringValue = "–"
    body.add.performClick(nil)
    let row = body.rows.last!
    precondition(row.from.isEditable && !row.remove.isHidden)
    let input = row.from.currentEditor() as! NSTextView
    input.insertText("::s", replacementRange: input.selectedRange())
    body.save.performClick(nil)
    precondition(settings.popover.isShown && body.message.textColor == .systemRed)
    precondition(AppSettings.inputReplacements == InputReplacements())
    settings.dismissPopover()

    let draft = open()
    let result = draft.rows.last!.to
    precondition(draft.rows.last!.from.stringValue == "::s" && draft.toggle.state == .off)
    precondition(draft.window!.makeFirstResponder(result))
    let editor = result.currentEditor() as! NSTextView
    editor.insertText("★", replacementRange: editor.selectedRange())
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(!settings.popover.isShown)
    let applied = AppSettings.inputReplacements
    precondition(!applied.enabled && !applied.rules[0].enabled && applied.rules[1].to == "–")
    precondition(applied.rules.last == .init(from: "::s", to: "★"))

    let reopened = open()
    reopened.rows.last!.remove.performClick(nil)
    precondition(reopened.rows.count == InputReplacements.defaults.count)
    reopened.cancel.performClick(nil)
    precondition(AppSettings.inputReplacements == applied)
    let keyboard = open()
    keyboard.add.performClick(nil)
    let field = keyboard.rows.last!.from.currentEditor() as! NSTextView
    field.insertText("##", replacementRange: field.selectedRange())
    field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!settings.popover.isShown && AppSettings.inputReplacements == applied)

    let reset = open()
    precondition(reset.rows.last!.to.stringValue == "★")
    reset.reset.performClick(nil)
    precondition(reset.rows.count == InputReplacements.defaults.count)
    precondition(reset.toggle.state == .off)
    reset.toggle.performClick(nil)
    reset.save.performClick(nil)
    precondition(AppSettings.inputReplacements.enabled && AppSettings.inputReplacements.rules == InputReplacements.defaults)
}
