import AppKit

/// One toolbar per active pane, above the scroll view so changing a heading's
/// height does not move a button out from under the pointer.
@MainActor
final class SelectionFormatController: NSObject {
    let bar = SelectionFormatBar(frame: .zero)
    private weak var owner: WorkspaceWindow?
    private weak var editor: OutlineEditor?
    private weak var displayedTree: Outline?
    private var range: NSRange?
    private var editing: WebLinkEdit?
    private weak var draftTree: Outline?
    private var draft: (edit: WebLinkEdit, value: String)?
    private var pending = false
    private var monitor: Any?
    private var scrollOrigin: NSPoint?
    var trackingSelection = false
    var canComment = false
    var isHidden: Bool { bar.isHidden }
    var previewsRows: Bool { !isHidden && bar.rowsOpen }
    var linkHighlight: NSRange? { !isHidden && bar.editingLink ? editing?.range : nil }

    init(owner: WorkspaceWindow? = nil) {
        self.owner = owner
        super.init()
        bar.onAction = { [weak self] action in self?.perform(action) ?? false }
        bar.onRowsChange = { [weak self] _ in self?.editor?.needsDisplay = true }
        bar.detectLink = { [weak self] in
            guard let self, let editor, displayedTree === editor.outline, range == editor.selectedRange() else { return nil }
            return SelectionFormatting(editor, target: editing?.range)?.automaticLink(in: editor)
        }
        bar.onLink = { [weak self] href in
            guard let self else { return "문서를 다시 선택하세요." }
            return submit(href)
        }
        bar.onReturnFocus = { [weak self] in
            guard let self, let editor else { return }
            editor.window?.makeFirstResponder(editor)
            if editing != nil { dismiss() }
            schedule()
        }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func observe(_ next: OutlineEditor?, in body: NSView) {
        if let next, editor === next, bar.superview === body {
            schedule()
            return
        }
        let center = NotificationCenter.default
        center.removeObserver(self)
        dismiss()
        editor?.selectionTools = nil
        editor = next
        bar.removeFromSuperview()
        guard let next, let clip = next.enclosingScrollView?.contentView else { return }
        next.selectionTools = self
        body.addSubview(bar)
        clip.postsBoundsChangedNotifications = true
        for name in [NSTextView.didChangeSelectionNotification, NSText.didEndEditingNotification] {
            center.addObserver(self, selector: #selector(schedule), name: name, object: next)
        }
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            center.addObserver(self, selector: #selector(schedule), name: name, object: clip)
        }
        center.addObserver(self, selector: #selector(schedule), name: NSControl.textDidEndEditingNotification,
                           object: bar.linkField)
        schedule()
    }

    @objc func schedule() {
        guard !pending, range != nil || (editor?.selectedRange().length ?? 0) > 0 else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            self?.pending = false
            self?.reposition()
        }
    }

    func dismiss() {
        guard range != nil || monitor != nil else { return }
        if let edit = editing {
            if bar.editingLink {
                let value = bar.linkField.currentEditor()?.string ?? bar.linkField.stringValue
                if !value.isEmpty && value != edit.link.address {
                    draft = (edit, value)
                    draftTree = displayedTree
                }
            }
            editing = nil
            editor?.needsDisplay = true
        }
        range = nil
        scrollOrigin = nil
        displayedTree = nil
        bar.reset()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func beginWebLinkEdit(_ edit: WebLinkEdit) {
        guard let editor, !trackingSelection else { return }
        dismiss()
        editing = edit
        range = editor.selectedRange()
        displayedTree = editor.outline
        reposition()
        guard editing == edit, !isHidden else { dismiss(); return }
        var value = edit.link.address
        if draftTree === editor.outline, draft?.edit == edit, let pending = draft?.value {
            value = pending
            draft = nil
        }
        bar.beginLink(value: value, automatic: edit.link.isAutomatic)
        editor.needsDisplay = true
    }

    private func watchSelectionEvents() {
        guard monitor == nil, !isHidden else { return }
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, !isHidden else { return event }
            if event.type == .keyDown {
                // AppKit may route keys to the popover instead of the editor window.
                guard bar.rowsOpen, let window = event.window,
                      window === bar.rowPopover.contentViewController?.view.window else { return event }
                return bar.handle(event) ? nil : event
            }
            guard event.window === bar.window,
                  let parent = bar.superview,
                  bar.hitTest(parent.convert(event.locationInWindow, from: nil)) == nil else { return event }
            if bar.editingLink && editing == nil {
                bar.suspendLink()
                bar.isHidden = true
            } else { dismiss() }
            return event
        }
    }

    private func configure(_ selection: SelectionFormatting, in editor: OutlineEditor) {
        bar.update(row: selection.rowStyle, states: selection.states, disabled: selection.disabled,
                   link: selection.link, canComment: canComment && editor.selectedCommentAnchor != nil,
                   motionEnabled: editor.motionEnabled, linkChoices: editing == nil && selection.offersLinkChoices(in: editor))
    }

    func reposition() {
        guard !trackingSelection, let editor, let window = editor.window, let body = bar.superview,
              let clip = editor.enclosingScrollView?.contentView, window === bar.window,
              editor.isEditable, editor.canFollow, !editor.isOutlineMode,
              editor.selectedRanges.count == 1 else { dismiss(); return }
        if range != editor.selectedRange() || ((bar.editingLink || bar.hasLinkDraft) && displayedTree !== editor.outline) {
            dismiss()
        }
        let linkFocused = bar.editingLink && window.firstResponder != nil
            && bar.linkField.currentEditor() === window.firstResponder
        if !linkFocused && bar.editingLink {
            if editing != nil { dismiss() } else { bar.suspendLink() }
        }
        let target = editing?.range ?? editor.selectedRange()
        guard target.length > 0, editing != nil || editor.selectedImageIndex == nil else { dismiss(); return }
        guard window.firstResponder === editor || linkFocused else {
            bar.closeRows()
            bar.isHidden = true
            return
        }
        let area = body.convert(clip.bounds, from: clip).intersection(body.bounds)
        guard let geometry = editor.formattingRects(for: target), !area.isEmpty else {
            if !bar.editingLink { dismiss() }
            return
        }
        let reflow = displayedTree !== editor.outline
        let pinned = range != nil && (reflow || scrollOrigin == clip.bounds.origin) && bar.pinsPosition
        guard let selection = SelectionFormatting(editor, target: target) else { dismiss(); return }
        range = editor.selectedRange()
        displayedTree = editor.outline
        configure(selection, in: editor)
        scrollOrigin = clip.bounds.origin
        bar.place(in: area, target: body.convert(geometry.first, from: editor),
                  selection: body.convert(geometry.all, from: editor), pinned: pinned)
        watchSelectionEvents()
    }

    private func perform(_ action: SelectionFormatBar.Action) -> Bool {
        guard let editor, editor.window?.firstResponder === editor, !isHidden,
              range == editor.selectedRange(), let current = SelectionFormatting(editor),
              current.disabled[action] == nil else { dismiss(); return false }
        if action == .link {
            guard displayedTree === editor.outline else { return false }
            editor.editWebLink(nil)
            return bar.editingLink
        }
        if action == .comment {
            guard let owner, owner.editor === editor, owner.canComment, editor.selectedCommentAnchor != nil else { return false }
            dismiss()
            owner.addComment(nil)
            return true
        }
        do {
            try current.applying(action, to: editor)
            if let updated = SelectionFormatting(editor) { configure(updated, in: editor) }
            schedule()
            return true
        } catch {
            editor.presentError(error)
            return false
        }
    }

    private func submit(_ href: String?) -> String? {
        guard let editor, editor.isEditable, displayedTree === editor.outline, range == editor.selectedRange(),
              let current = SelectionFormatting(editor, target: editing?.range), current.disabled[.link] == nil else {
            return "원래 선택 영역을 다시 확인하세요."
        }
        if let editing {
            guard WebLinkEdit(editor, range: editing.range) == editing else { return "원래 링크를 다시 확인하세요." }
            if let href, href.utf8.elementsEqual(editing.link.address.utf8) { return nil }
            if editing.link.isAutomatic, let href {
                do {
                    try editing.replaceAddressText(href, in: editor)
                    return nil
                } catch { return error.localizedDescription }
            }
        }
        let address = href.flatMap { URL(string: $0)?.absoluteString }
        guard href == nil || (address != nil && InlineStyle(href: href).isValid && InlineStyle(href: address).isValid)
        else { return "http 또는 https 주소를 입력하세요." }
        do {
            try current.applying(.link, to: editor, href: address)
            displayedTree = editor.outline
            return nil
        } catch { return error.localizedDescription }
    }
}

private extension OutlineEditor {
    // Intersect with the TextKit viewport before measuring a document-wide selection.
    func formattingRects(for selection: NSRange) -> (first: NSRect, all: NSRect)? {
        var range = selection
        if let manager = textLayoutManager, let viewport = manager.textViewportLayoutController.viewportRange {
            let start = manager.offset(from: manager.documentRange.location, to: viewport.location)
            let end = manager.offset(from: manager.documentRange.location, to: viewport.endLocation)
            range = NSIntersectionRange(range, NSRange(location: start, length: end - start))
        }
        let visible = visibleRect
        var first: NSRect?
        var all = NSRect.null
        enumerateCommentRects(for: range) { rect in
            if rect.minY > visible.maxY { return false }
            guard rect.intersects(visible), rect.width > 0 else { return true }
            if first == nil { first = rect }
            all = all.union(rect)
            return true
        }
        return first.map { ($0, all) }
    }
}
