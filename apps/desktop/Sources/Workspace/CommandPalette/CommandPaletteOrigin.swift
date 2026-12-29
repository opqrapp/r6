import AppKit

/// Pin a command to its invoking tab and view, even when two windows share a document.
@MainActor
struct CommandPaletteOrigin {
    private weak var space: PaneWorkspace?
    private weak var editor: OutlineEditor?
    private weak var outline: Outline?
    private weak var target: NSResponder?
    private let pane: UUID?
    private let tab: UUID?
    private let branch: UInt64?
    private let editorSelection: [NSValue]?
    private let selection: [NSValue]?
    private let text: String?

    init(_ owner: WorkspaceWindow, window: NSWindow) {
        pane = owner.paneLayout.activePane
        tab = owner.paneLayout.activeTab?.id
        space = owner.space
        editor = owner.editor
        outline = owner.editor?.outline
        branch = owner.editor?.focusID
        editorSelection = owner.editor?.selectedRanges
        let responder = window.firstResponder
        let input = responder as? NSTextView
        // The window may reuse the same field editor for several unrelated controls.
        let control = input?.isFieldEditor == true ? input?.delegate as? NSControl : nil
        target = control ?? responder
        selection = input?.selectedRanges
        text = control == nil ? nil : input?.string
    }

    private func validTarget(in owner: WorkspaceWindow, window: NSWindow) -> Bool {
        guard owner.window === window, owner.space === space, owner.paneLayout.activePane == pane,
              owner.paneLayout.activeTab?.id == tab, owner.editor === editor,
              let target, !owner.panes.switching, window.attachedSheet == nil else { return false }
        if let view = target as? NSView {
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor else { return false }
        }
        return true
    }

    func isCurrent(in owner: WorkspaceWindow, window: NSWindow) -> Bool {
        guard validTarget(in: owner, window: window), owner.editor?.outline === outline,
              owner.editor?.focusID == branch, owner.editor?.selectedRanges == editorSelection else { return false }
        let input = window.firstResponder as? NSTextView
        if let text { return input?.delegate === target && input?.string == text && input?.selectedRanges == selection }
        return window.firstResponder === target && input?.selectedRanges == selection
    }

    func restore(in owner: WorkspaceWindow, window: NSWindow) -> Bool {
        guard validTarget(in: owner, window: window), let target else { return false }
        // Commands invoked from a sidebar can still refer to the active editor's branch or rows.
        guard window.makeFirstResponder(target), owner.editor?.outline === outline,
              owner.editor?.focusID == branch, owner.editor?.selectedRanges == editorSelection else { return false }
        guard let selection else { return window.firstResponder === target }
        guard let input = window.firstResponder as? NSTextView else { return false }
        if let text {
            guard input.delegate === target, input.string == text else { return false }
            if input.selectedRanges != selection {
                input.setSelectedRanges(selection, affinity: .downstream, stillSelecting: false)
            }
        } else if input !== target { return false }
        return input.selectedRanges == selection
    }
}
