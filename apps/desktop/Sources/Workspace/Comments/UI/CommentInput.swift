import AppKit

/// Text editing in the composer must never undo changes in the outline.
final class CommentInput: NSTextView, @MainActor NSTextStorageDelegate {
    private let history = UndoManager()
    private var composingAtKeyDown = false
    weak var composer: CommentComposer?
    override var undoManager: UndoManager? { history }

    private var measured: (width: CGFloat, height: CGFloat)?

    func wrappedHeight(width: CGFloat) -> CGFloat {
        if let measured, measured.width == width { return measured.height }
        let text = string
        // Pasting a whole page never needs to measure more than the visible six lines.
        guard text.utf8.count <= 2048 else { return 120 }
        let sample = text.hasSuffix("\n") ? text + " " : text
        let size = NSSize(width: max(1, width - 24), height: 120)
        let bounds = (sample as NSString).boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: [.font: font ?? NSFont.r6Font(ofSize: 14)])
        let height = min(120, max(47, ceil(bounds.height) + 10))
        measured = (width, height)
        return height
    }

    // A long paste or explicit line break already needs its own tool row.
    var singleLineWidth: CGFloat {
        let text = string
        guard text.utf8.count <= 1024, text.rangeOfCharacter(from: .newlines) == nil else {
            return .greatestFiniteMagnitude
        }
        return ceil(text.size(withAttributes: [.font: font ?? NSFont.r6Font(ofSize: 14)]).width)
    }

    // AppKit can copy the first character's attributes into plain text pasted before it.
    func textStorage(_ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions,
                     range: NSRange, changeInLength delta: Int) {
        if mask.contains(.editedCharacters) { measured = nil }
        guard mask.contains(.editedCharacters), !history.isUndoing, !history.isRedoing,
              range.length > 0 else { return }
        storage.removeAttribute(CommentDraft.mention, range: range)
    }

    // A pending mark in either unfocused view would block document sync.
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (window?.windowController as? WorkspaceWindow)?.editor?.finishComposition()
        composer?.setFocused(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        if hasMarkedText() { unmarkText() }
        guard super.resignFirstResponder() else { return false }
        composer?.setFocused(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        composingAtKeyDown = hasMarkedText()
        defer { composingAtKeyDown = false }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if composingAtKeyDown || hasMarkedText() {
            switch selector {
            case #selector(insertNewline(_:)):
                if hasMarkedText() { unmarkText() }
            case #selector(cancelOperation(_:)):
                if hasMarkedText() { insertText("", replacementRange: markedRange()) }
            default: super.doCommand(by: selector)
            }
            return
        }
        guard let composer else { return super.doCommand(by: selector) }
        switch selector {
        case #selector(insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                super.insertNewline(nil)
            } else { composer.confirm() }
        case #selector(cancelOperation(_:)): composer.escape()
        case #selector(moveDown(_:)) where composer.hasSuggestions: composer.step(1)
        case #selector(moveUp(_:)) where composer.hasSuggestions: composer.step(-1)
        case #selector(insertTab(_:)) where composer.hasSuggestions: composer.pick()
        default: super.doCommand(by: selector)
        }
    }
}
