import AppKit

/// Tracks a text anchor while the shared comment panel overlays the editor.
@MainActor
final class CommentPopup: NSObject {
    private unowned let owner: WorkspaceWindow
    private let panel: CommentPanel
    private var source: (anchor: CommentAnchor, position: CommentPosition?)?
    private var monitor: Any?
    private var pending = false
    var onDismiss: (() -> Void)?
    var onPlacementChange: (() -> Void)?

    init(owner: WorkspaceWindow, panel: CommentPanel) {
        self.owner = owner
        self.panel = panel
        super.init()
        panel.onPopupHeightChange = { [weak self] in self?.reposition() }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func start(_ anchor: CommentAnchor, in editor: OutlineEditor, selected: Bool) {
        if !selected && !editor.revealComment(anchor) {
            // Keep an orphaned draft available for copying in the document panel.
            detach()
            return
        }
        // Keyboard actions can target a selection that has scrolled out of view.
        let position = editor.commentPosition(for: anchor)
        if position == nil { editor.scrollRangeToVisible(editor.selectedRange()) }
        attach(to: anchor, near: position)
    }

    func attach(to anchor: CommentAnchor, near position: CommentPosition? = nil) {
        // There is no text rectangle for the popover. Use the same composer in the document panel.
        if anchor.emptyRow == true { detach(); return }
        source = (anchor, position ?? owner.editor?.commentPosition(for: anchor))
        guard !panel.isPopup else { return }
        panel.isPopup = true
        let width = owner.editor?.visibleRect.width ?? 0
        panel.showsPopupQuote = width < CommentMarginPlacement.minimumViewport || owner.paneLayout.groups.count > 1
        observeEditor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown,
                                                              .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, event.window === self.panel.window else { return event }
            return self.handle(event)
        }
    }

    @objc func detach() {
        guard panel.isPopup else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self)
        source = nil
        panel.isPopup = false
        panel.showsPopupQuote = false
    }

    func observeEditor() {
        guard panel.isPopup, let editor = owner.editor else { return }
        let center = NotificationCenter.default
        center.removeObserver(self)
        center.addObserver(self, selector: #selector(detach), name: NSWindow.willCloseNotification, object: owner.window)
        if let clip = editor.enclosingScrollView?.contentView {
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                center.addObserver(self, selector: #selector(schedule), name: name, object: clip)
            }
        }
        center.addObserver(self, selector: #selector(schedule), name: NSTextStorage.didProcessEditingNotification,
                           object: editor.textStorage)
        schedule()
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyDown {
            // The input handles its own IME, @ completion and edit cancellation.
            guard event.keyCode == 53, event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                  let editor = owner.editor, owner.window?.firstResponder === editor, !editor.hasMarkedText(),
                  editor.composition.pending == nil, editor.rowDrag == nil else { return event }
            onDismiss?()
            return nil
        }
        if !panel.bounds.contains(panel.convert(event.locationInWindow, from: nil)) { onDismiss?() }
        return event
    }

    @objc private func schedule() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pending = false
            reposition(afterLayout: true)
        }
    }

    func reposition(afterLayout: Bool = false) {
        guard let source, !panel.isHidden, let editor = owner.editor,
              !editor.restoringTree, editor.composition.pending == nil, !editor.hasMarkedText() else { return }
        let detail = owner.detail
        let prompt = panel.composer.agent != nil
        let position = prompt ? nil : source.position
        var rects = editor.commentRects(for: source.anchor, near: position)
        // A replacement editor may not have drawn its first frame when the scheduled check runs.
        if afterLayout, rects == nil, prompt || editor.visibleRows().isEmpty {
            editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
            rects = editor.commentRects(for: source.anchor, near: position)
        }
        guard let rects else {
            // A remote refresh installs the editor before restoring the viewport.
            if !afterLayout { schedule() }
            else if owner.window?.isVisible == true {
                if prompt && !editor.hasCommentTarget(source.anchor.displayAnchor) {
                    // Keep the same input and its selection available when a collaborator removes the row.
                    owner.commentUI.expand()
                } else { onDismiss?() }
            }
            return
        }
        let clip = editor.enclosingScrollView?.contentView
        let visible = clip.map { detail.convert($0.bounds, from: $0).intersection(detail.body.frame) } ?? detail.body.frame
        // A very short split has no room for the quote and the reply field together.
        let tagged = source.anchor.rowMention != nil
        let enoughWidth = tagged ? CommentPlacement.width(in: visible) >= CommentPanel.minimumWidth
                                 : visible.width >= CommentPanel.width
        let fits = prompt || (enoughWidth && visible.height >= 300)
        let area = fits ? visible : detail.body.frame
        let viewport = editor.visibleRect
        var side: NSRect?
        if !prompt, !owner.commentUI.isDocumentOpen,
           viewport.width >= CommentMarginPlacement.minimumViewport, owner.paneLayout.groups.count == 1 {
            let height = min(panel.preferredPopupHeight, CommentPlacement.maximumHeight)
            side = CommentMarginPlacement.frame(in: viewport, mark: rects.target, height: height,
                                                below: viewport.minY, occupied: editor.commentMarginObstacles(),
                                                width: CommentPanel.width)
        }
        // Base quotation visibility on width, not height. Adding the quote changes the measured height.
        let narrow = viewport.width < CommentMarginPlacement.minimumViewport || owner.paneLayout.groups.count > 1
        if panel.showsPopupQuote != narrow {
            panel.showsPopupQuote = narrow
            if !panel.isHidden {
                DispatchQueue.main.async { [weak self] in
                    guard let self, panel.isPopup, panel.showsPopupQuote == narrow else { return }
                    onPlacementChange?()
                }
            }
        }
        let height = prompt ? panel.promptHeight(for: CommentPlacement.width(in: area)) : panel.preferredPopupHeight
        let selection = tagged && !prompt ? rects.row.union(rects.selection) : rects.selection
        let frame = side.map { detail.convert($0, from: editor) } ??
            CommentPlacement.frame(in: area, target: detail.convert(rects.target, from: editor),
                                   selection: detail.convert(selection, from: editor),
                                   line: detail.convert(rects.line, from: editor),
                                   height: height, compactMinimum: panel.compactPopupHeight,
                                   promptRow: prompt ? detail.convert(rects.row, from: editor) : nil)
        if prompt && frame.isEmpty {
            // Wait out a split resize before moving the same editor into the document panel.
            if afterLayout { owner.commentUI.expand() }
            else { schedule() }
            return
        }
        if !frame.isEmpty, panel.frame != frame { panel.frame = frame }
    }
}
