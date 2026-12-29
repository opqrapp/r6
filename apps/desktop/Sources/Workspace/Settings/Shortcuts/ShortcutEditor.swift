import AppKit

extension WorkspaceWindow {
    @objc func showKeyboardShortcuts(_ sender: Any?) { openKeyboardShortcuts(using: .shared) }

    @objc func showKeybindingsJSON(_ sender: Any?) {
        guard shortcutEditor == nil else { return }
        openKeyboardShortcuts(using: .shared)
        shortcutEditor?.settings.openJSON()
    }

    func openKeyboardShortcuts(using center: DesktopCommandCenter, commandID: String? = nil) {
        guard canShowCommandPalette, let window, let root = window.contentView else { return }
        commandChord.cancel()
        let editor = ShortcutEditor(owner: self, window: window, center: center)
        shortcutEditor = editor
        editor.present(in: root, commandID: commandID)
    }
}

final class ShortcutEditor: NSView {
    private weak var owner: WorkspaceWindow?
    private let origin: CommandPaletteOrigin
    let settings: ShortcutSettings

    fileprivate init(owner: WorkspaceWindow, window: NSWindow, center: DesktopCommandCenter) {
        self.owner = owner
        origin = CommandPaletteOrigin(owner, window: window)
        settings = ShortcutSettings(center: center)
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        addSubview(settings)
        settings.onClose = { [weak self] in self?.close() }
    }

    required init?(coder: NSCoder) { nil }

    fileprivate func present(in root: NSView, commandID: String?) {
        frame = root.bounds
        root.addSubview(self, positioned: .above, relativeTo: nil)
        layoutSubtreeIfNeeded()
        if let commandID {
            settings.toolbar.filter("@command:" + commandID)
            settings.table.focusSelection()
        } else {
            settings.toolbar.focus()
        }
        guard settings.toolbar.search.currentEditor() != nil || window?.firstResponder === settings.table.list
        else { close(); return }
    }

    func close() {
        guard let owner, let window, owner.shortcutEditor === self, !settings.toolbar.composing else { return }
        if let json = settings.jsonEditor { json.requestClose(); return }
        if let overlay = settings.overlay { overlay.cancel(); return }
        if settings.table.editingWhen { settings.table.cancelWhen(); return }
        dismiss()
        _ = origin.restore(in: owner, window: window)
    }

    func canLeaveWorkspace() -> Bool {
        guard let json = settings.jsonEditor, json.hasChanges else { return true }
        window?.makeKeyAndOrderFront(nil)
        json.requestClose()
        return false
    }

    func dismiss() {
        if owner?.shortcutEditor === self { owner?.shortcutEditor = nil }
        settings.overlay?.recorder.onBlur = nil
        settings.toolbar.recorder.onBlur = nil
        removeFromSuperview()
    }

    override func mouseDown(with event: NSEvent) {
        guard !settings.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        close()
    }

    // The application calls this before AppKit can route a recorded key to the main menu.
    func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, event.type == .keyDown else { return false }
        let toolbar = settings.toolbar
        if let json = settings.jsonEditor { return json.handle(event) }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let recorder = window.firstResponder as? ShortcutRecorder {
            if let overlay = settings.overlay, flags == .shift && event.keyCode == 48 {
                window.makeFirstResponder(overlay.condition)
                return true
            }
            return recorder.performKeyEquivalent(with: event)
        }
        if settings.table.editingWhen || settings.overlay != nil {
            if flags == .command, CommandStroke(event: event)?.key == "w" { close(); return true }
            if flags.isEmpty, event.keyCode == 53,
               (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true {
                close()
                return true
            }
            return false
        }
        let list = settings.table.list
        if window.firstResponder === list, list.handle(event) { return true }
        if (flags.isEmpty || flags == .shift), event.keyCode == 48, !toolbar.composing {
            if window.firstResponder === list { toolbar.focus() }
            else { settings.table.focusSelection() }
            return true
        }
        guard flags.contains(.command), let key = CommandStroke(event: event)?.key else { return false }
        if flags == .command && ["a", "c", "x", "v", "z", "q", "m", "h"].contains(key)
            || flags == [.command, .shift] && key == "z"
            || flags == [.command, .option] && key == "h" || key == "\u{0060}" { return false }
        if toolbar.composing { return true }
        if flags == .command, event.keyCode == 125 { settings.table.focusSelection() }
        else if flags == .command, key == "f" { toolbar.focus() }
        else if flags == .command, key == "w" { close() }
        else if flags == [.command, .option], key == "k" { toolbar.toggleRecording() }
        else if flags == [.command, .option], key == "p" { toolbar.toggleSort() }
        else if [51, 117, 123, 124, 126].contains(event.keyCode) { return false }
        return true
    }

    override func layout() {
        super.layout()
        let width = min(908, max(0, bounds.width - 40))
        let height = min(642, max(0, bounds.height - 72))
        settings.frame = NSRect(x: floor(bounds.midX - width / 2), y: floor(bounds.midY - height / 2),
                                width: width, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.15).setFill()
        bounds.fill()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowColor = .black.withAlphaComponent(0.24)
        shadow.set()
        NSColor.padoPaper.setFill()
        NSBezierPath(roundedRect: settings.frame, xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
