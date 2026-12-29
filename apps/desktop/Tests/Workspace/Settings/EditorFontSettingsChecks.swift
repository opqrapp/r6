import AppKit

@MainActor
func checkEditorFontSettings(_ settings: SettingsSidebar) {
    let compact = SettingsSidebar()
    let height = SidebarColumn.requiredHeight([.settings]) - SidebarColumn.headerHeight
    compact.frame = NSRect(x: 0, y: 0, width: SidebarColumn.minimumWidth, height: height)
    compact.refresh()
    compact.layoutSubtreeIfNeeded()
    precondition(compact.systemScrollbars.frame.minY == compact.motion.frame.maxY)
    precondition(compact.systemScrollbars.fittingSize.width <= compact.systemScrollbars.frame.width)
    precondition(compact.editorFont.frame.minY == compact.systemScrollbars.frame.maxY)
    precondition(compact.editorFont.frame.width == compact.bounds.width)
    precondition(compact.shortcuts.frame.maxY == compact.replacements.frame.minY)
    precondition(compact.shortcuts.frame.width == compact.bounds.width)
    precondition(!compact.sync.isHidden && compact.release.frame.maxY <= height)

    let original = AppSettings.editorFont
    defer { AppSettings.editorFont = original }
    AppSettings.editorFont = EditorFont()
    func open() -> EditorFontSettings {
        settings.editorFont.performClick(nil)
        precondition(settings.editorFont.expanded && settings.popover.isShown)
        let detail = settings.popover.contentViewController as! SettingsDetail
        return detail.body as! EditorFontSettings
    }

    let body = open()
    precondition(body.family.indexOfSelectedItem == 0 && body.pointSize.stringValue == "18 pt")
    precondition(!body.reset.isEnabled)
    let name = "Menlo"
    body.family.selectItem(withTitle: name)
    precondition(body.family.sendAction(body.family.action, to: body.family.target))
    precondition(AppSettings.editorFont == EditorFont(family: name) && body.reset.isEnabled)
    body.increase.performClick(nil)
    precondition(AppSettings.editorFont == EditorFont(family: name, size: 19))
    let saved = UserDefaults.standard.dictionary(forKey: "r6.editor.font")
    precondition(EditorFont(stored: saved) == AppSettings.editorFont)
    precondition(body.pointSize.stringValue == "19 pt" && settings.popover.isShown)
    settings.cancelOperation(nil)
    precondition(!settings.popover.isShown && settings.window?.firstResponder === settings.editorFont)

    let reopened = open()
    precondition(reopened.family.titleOfSelectedItem == name && reopened.pointSize.stringValue == "19 pt")
    reopened.family.selectItem(at: 0)
    precondition(reopened.family.sendAction(reopened.family.action, to: reopened.family.target))
    precondition(AppSettings.editorFont == EditorFont(size: 19))
    reopened.decrease.performClick(nil)
    precondition(AppSettings.editorFont == EditorFont())
    AppSettings.editorFont = EditorFont(family: name, size: EditorFont.sizes.lowerBound)
    precondition(!reopened.decrease.isEnabled && reopened.increase.isEnabled)
    AppSettings.editorFont = EditorFont(family: name, size: EditorFont.sizes.upperBound)
    precondition(reopened.decrease.isEnabled && !reopened.increase.isEnabled)
    reopened.reset.performClick(nil)
    precondition(AppSettings.editorFont == EditorFont() && !reopened.reset.isEnabled)
    precondition(UserDefaults.standard.object(forKey: "r6.editor.font") == nil)
    precondition(reopened.family.indexOfSelectedItem == 0 && reopened.pointSize.stringValue == "18 pt")
    settings.dismissPopover()
}
