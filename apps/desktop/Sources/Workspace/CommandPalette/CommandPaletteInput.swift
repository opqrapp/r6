import AppKit

final class CommandPaletteCell: NSTextFieldCell {
    let input = CommandPaletteInput(frame: .zero)

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        input.isFieldEditor = true
        return input
    }
}

final class CommandPaletteInput: NSTextView {
    weak var palette: CommandPalette?
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    private var composingAtKeyDown = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let window, window.firstResponder === self, event.window === window,
              event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        // Keep standard text editing, window switching and application shortcuts native.
        let flags = event.modifierFlags.intersection([.control, .option, .shift])
        let key = CommandShortcut(event: event)?.key ?? event.charactersIgnoringModifiers?.lowercased() ?? ""
        let navigation = [123, 124, 125, 126, 51, 117, 115, 119].contains(event.keyCode)
        let standard = flags.isEmpty && ["a", "c", "v", "x", "z", "h", "m", "q"].contains(key)
        if navigation || standard || key == "`" || (flags == .shift && key == "z") || (flags == .option && key == "h") {
            return super.performKeyEquivalent(with: event)
        }
        if flags.isEmpty, key == "w", !hasMarkedText() { palette?.cancel() }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.isARepeat && [36, 76, 53].contains(event.keyCode) { return }
        composingAtKeyDown = hasMarkedText()
        defer { composingAtKeyDown = false }
        super.keyDown(with: event)
        if composingAtKeyDown && !hasMarkedText() { palette?.refresh() }
    }

    override func doCommand(by selector: Selector) {
        // An IME may finish composition and forward Return or Escape in one event.
        if composingAtKeyDown || hasMarkedText() {
            switch selector {
            case #selector(insertNewline(_:)):
                if hasMarkedText() { unmarkText() }
            case #selector(cancelOperation(_:)):
                if hasMarkedText() { insertText("", replacementRange: markedRange()) }
            case #selector(moveUp(_:)), #selector(moveDown(_:)), #selector(insertTab(_:)), #selector(insertBacktab(_:)): break
            default: super.doCommand(by: selector)
            }
            return
        }
        guard let palette else { return super.doCommand(by: selector) }
        switch selector {
        case #selector(insertNewline(_:)): palette.chooseSelection()
        case #selector(cancelOperation(_:)): palette.cancel()
        case #selector(moveUp(_:)), #selector(insertBacktab(_:)): palette.results.step(forward: false)
        case #selector(moveDown(_:)), #selector(insertTab(_:)): palette.results.step(forward: true)
        default: super.doCommand(by: selector)
        }
    }
}
