import AppKit

/// Text editing in the composer must never undo changes in the outline.
final class CommentInput: NSTextView, @MainActor NSTextStorageDelegate {
    private let history = UndoManager()
    private var composingAtKeyDown = false
    weak var composer: CommentComposer?
    override var undoManager: UndoManager? { history }

    // AppKit can copy the first character's attributes into plain text pasted before it.
    func textStorage(_ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions,
                     range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters), !history.isUndoing, !history.isRedoing,
              range.length > 0 else { return }
        storage.removeAttribute(CommentDraft.mention, range: range)
    }

    // A pending mark in either unfocused view would block document sync.
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (window?.windowController as? WorkspaceWindow)?.editor?.finishComposition()
        return true
    }

    override func resignFirstResponder() -> Bool {
        if hasMarkedText() { unmarkText() }
        return super.resignFirstResponder()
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
