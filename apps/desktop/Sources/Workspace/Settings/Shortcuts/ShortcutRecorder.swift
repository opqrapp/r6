import AppKit

/// Search records Return as a key. The binding editor supplies onAccept to reserve it for saving.
final class ShortcutRecorder: NSView {
    var onCapture: ((CommandShortcut?) -> Void)?
    var onEscape: (() -> Void)?
    var onAccept: (() -> Void)?
    var onBlur: (() -> Void)?
    private var shortcut: CommandShortcut?

    override var acceptsFirstResponder: Bool { true }

    func clear() { shortcut = nil }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if capture(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !capture(event) { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        guard let onEscape, window?.firstResponder === self else { return super.cancelOperation(sender) }
        clear()
        onEscape()
    }

    private func capture(_ event: NSEvent) -> Bool {
        guard let onCapture, let window, window.isKeyWindow, window.firstResponder === self, event.window === window,
              !isHiddenOrHasHiddenAncestor, event.type == .keyDown else { return false }
        if event.isARepeat { return true }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty {
            if event.keyCode == 53 { cancelOperation(nil); return true }
            if let onAccept, event.keyCode == 36 || event.keyCode == 76 { onAccept(); return true }
        }
        guard let stroke = CommandStroke(event: event) else {
            clear()
            onCapture(nil)
            return true
        }
        if let previous = shortcut, previous.second == nil {
            shortcut = CommandShortcut(first: previous.first, second: stroke)
        } else {
            shortcut = CommandShortcut(first: stroke)
        }
        onCapture(shortcut)
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            center.addObserver(self, selector: #selector(resignedKey), name: NSWindow.didResignKeyNotification,
                               object: newWindow)
        }
    }

    @objc private func resignedKey() {
        if window?.firstResponder === self { onBlur?() }
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        // Let the owner inspect the new first responder after the focus transition.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, window.firstResponder !== self else { return }
            onBlur?()
        }
        return true
    }
}
