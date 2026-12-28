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

    init(owner: WorkspaceWindow, panel: CommentPanel) {
        self.owner = owner
        self.panel = panel
        super.init()
        panel.onPopupHeightChange = { [weak self] in self?.reposition() }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func attach(to anchor: CommentAnchor, near position: CommentPosition? = nil) {
        // There is no text rectangle for the popover. Use the same composer in the document panel.
        if anchor.emptyRow == true { detach(); return }
        source = (anchor, position ?? owner.editor?.commentPosition(for: anchor))
        guard !panel.isPopup else { return }
        panel.isPopup = true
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
        var rects = editor.commentRects(for: source.anchor, near: source.position)
        // A replacement editor may not have drawn its first frame when the scheduled check runs.
        if afterLayout, rects == nil, editor.visibleRows().isEmpty {
            editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
            rects = editor.commentRects(for: source.anchor, near: source.position)
        }
        guard let rects else {
            // A remote refresh installs the editor before restoring the viewport.
            if !afterLayout { schedule() }
            else if owner.window?.isVisible == true { onDismiss?() }
            return
        }
        let clip = editor.enclosingScrollView?.contentView
        let visible = clip.map { detail.convert($0.bounds, from: $0) } ?? detail.body.frame
        // A very short split has no room for the quote and the reply field together.
        let fits = visible.width >= CommentPanel.width && visible.height >= 300
        let area = fits ? visible : detail.body.frame
        let frame = CommentPlacement.frame(in: area,
                                           target: detail.convert(rects.target, from: editor),
                                           selection: detail.convert(rects.selection, from: editor),
                                           line: detail.convert(rects.line, from: editor),
                                           height: panel.preferredPopupHeight, compactMinimum: panel.compactPopupHeight)
        if !frame.isEmpty, panel.frame != frame { panel.frame = frame }
    }
}
