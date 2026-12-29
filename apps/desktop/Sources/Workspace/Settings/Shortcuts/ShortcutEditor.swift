import AppKit

extension WorkspaceWindow {
    @objc func showKeyboardShortcuts(_ sender: Any?) { openKeyboardShortcuts(using: .shared) }

    @objc func showKeybindingsJSON(_ sender: Any?) {
        guard shortcutEditor == nil else { return }
        openKeyboardShortcuts(using: .shared)
        shortcutEditor?.settings.openJSON()
    }

    func openKeyboardShortcuts(using center: DesktopCommandCenter, commandID: String? = nil) {
        guard canShowCommandPalette, let window else { return }
        commandChord.cancel()
        let editor = ShortcutEditor(parent: window, center: center)
        shortcutEditor = editor
        let origin = CommandPaletteOrigin(self, window: window)
        window.beginSheet(editor) { [weak self, weak window, weak editor] response in
            guard let self, let editor, shortcutEditor === editor else { return }
            shortcutEditor = nil
            if response == .OK, let window { _ = origin.restore(in: self, window: window) }
        }
        if let commandID {
            editor.settings.toolbar.filter("@command:" + commandID)
            editor.settings.table.focusSelection()
        } else {
            editor.settings.toolbar.focus()
        }
    }
}

final class ShortcutEditor: NSPanel {
    let settings: ShortcutSettings
    private var ending = false

    fileprivate init(parent: NSWindow, center: DesktopCommandCenter) {
        let size = parent.contentLayoutRect.size
        let rect = NSRect(x: 0, y: 0, width: min(800, max(610, size.width - 80)),
                          height: min(540, max(310, size.height - 96)))
        settings = ShortcutSettings(center: center)
        super.init(contentRect: rect, styleMask: .titled, backing: .buffered, defer: false)
        title = "키보드 단축키"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = settings
        settings.layoutSubtreeIfNeeded()
        initialFirstResponder = settings.toolbar.search
        settings.onClose = { [weak self] in self?.requestClose() }
    }

    required init?(coder: NSCoder) { nil }

    override func performClose(_ sender: Any?) { requestClose() }

    override func cancelOperation(_ sender: Any?) {
        if let recorder = firstResponder as? ShortcutRecorder, !recorder.isHiddenOrHasHiddenAncestor {
            recorder.cancelOperation(sender)
        } else if settings.toolbar.search.currentEditor() != nil {
            settings.toolbar.cancelSearch()
        } else {
            requestClose()
        }
    }

    func requestClose() {
        guard !ending, (firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return }
        if let json = settings.jsonEditor { json.requestClose(); return }
        if let editor = settings.bindingEditor { editor.cancel(); return }
        if settings.table.editingWhen { settings.table.cancelWhen(); return }
        dismiss(restoringFocus: true)
    }

    func canLeaveWorkspace() -> Bool {
        guard let json = settings.jsonEditor, json.hasChanges else { return true }
        makeKeyAndOrderFront(nil)
        json.requestClose()
        return false
    }

    func dismiss(restoringFocus: Bool = false) {
        guard !ending, let parent = sheetParent else { return }
        ending = true
        settings.bindingEditor?.recorder.onBlur = nil
        settings.toolbar.recorder.onBlur = nil
        parent.endSheet(self, returnCode: restoringFocus ? .OK : .cancel)
    }

    // The application calls this before AppKit can route a recorded key to the main menu.
    func handle(_ event: NSEvent) -> Bool {
        guard event.window === self, event.type == .keyDown, isKeyWindow else { return false }
        guard !ending else { return true }
        if let json = settings.jsonEditor { return json.handle(event) }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let recorder = firstResponder as? ShortcutRecorder, !recorder.isHiddenOrHasHiddenAncestor {
            if let editor = settings.bindingEditor, flags == .shift && event.keyCode == 48 {
                makeFirstResponder(editor.condition)
                return true
            }
            return recorder.performKeyEquivalent(with: event)
        }
        let composing = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
        if flags.isEmpty, event.keyCode == 53 {
            guard !composing else { return false }
            if !event.isARepeat { cancelOperation(nil) }
            return true
        }
        let toolbar = settings.toolbar
        let editing = settings.table.editingWhen || settings.bindingEditor != nil
        if !editing {
            let list = settings.table.list
            if firstResponder === list, list.handle(event) { return true }
            if (flags.isEmpty || flags == .shift), event.keyCode == 48, !composing {
                if firstResponder === list { toolbar.focus() }
                else { settings.table.focusSelection() }
                return true
            }
        }
        guard flags.contains(.command), let key = CommandStroke(event: event)?.key else { return false }
        if flags == .command && ["a", "c", "x", "v", "z", "q", "m", "h"].contains(key)
            || flags == [.command, .shift] && key == "z"
            || flags == [.command, .option] && key == "h" || key == "`" { return false }
        if composing { return true }
        if flags == .command, key == "w" {
            if !event.isARepeat { requestClose() }
            return true
        }
        if !editing, flags == .command, event.keyCode == 125 { settings.table.focusSelection() }
        else if [51, 117, 123, 124, 125, 126].contains(event.keyCode) { return false }
        else if editing { return true }
        else if flags == .command, key == "f" { toolbar.focus() }
        else if flags == [.command, .option], key == "k" { toolbar.toggleRecording() }
        else if flags == [.command, .option], key == "p" { toolbar.toggleSort() }
        return true
    }
}
