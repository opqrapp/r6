import AppKit

extension OutlineEditor {
    var inlinePanel: EditorInlinePanel? {
        subviews.first { $0 is EditorInlinePanel } as? EditorInlinePanel
    }
}

/// The draft belongs to this editor and an unchanged span of one workspace row.
final class EditorInlinePanel: NSView {
    private let row: Row
    private let rowID: String
    private let column: Int
    private let input: NSTextField
    private let height: (CGFloat) -> CGFloat
    let form: NSView

    init?(in editor: OutlineEditor, at index: Int, form: NSView, input: NSTextField,
          height: @escaping (CGFloat) -> CGFloat) {
        if let previous = editor.inlinePanel {
            previous.focus()
            return nil
        }
        guard editor.canFollow, editor.isEditable, let length = editor.textStorage?.length,
              (0..<length).contains(index) else { return nil }
        let line = editor.lines[editor.line(at: index)]
        row = editor.outline.rows[line.row]
        guard let id = editor.workspace?.ids[row.id] else { return nil }
        rowID = id
        column = index - line.start
        self.form = form
        self.input = input
        self.height = height
        super.init(frame: .zero)
        addSubview(form)
        editor.addSubview(self, positioned: .above, relativeTo: nil)
        if let clip = editor.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(reposition), name: name, object: clip)
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(textChanged),
            name: NSTextStorage.didProcessEditingNotification, object: editor.textStorage)
        reposition()
    }

    required init?(coder: NSCoder) { nil }

    // Other rows may move during an edit. Never apply a stale offset to a different row.
    private var position: Int? {
        guard let editor = superview as? OutlineEditor, editor.canFollow,
              editor.workspace?.ids[row.id] == rowID, let index = editor.visibleIndex(ofID: row.id) else { return nil }
        let line = editor.lines[index]
        let current = editor.outline.rows[line.row]
        guard current.style == row.style, current.text.utf8.elementsEqual(row.text.utf8) else { return nil }
        let (offset, overflow) = line.start.addingReportingOverflow(column)
        return overflow ? nil : offset
    }

    func target() throws -> (OutlineEditor, Int) {
        guard let editor = superview as? OutlineEditor, editor.isEditable, editor.window != nil,
              let position else { throw WorkspaceIssue("원래 위치가 바뀌었습니다. 다시 선택해 주세요.") }
        editor.onPaneActivate?()
        return (editor, position)
    }

    func focus() {
        if let position, let editor = superview as? OutlineEditor {
            editor.scrollRangeToVisible(NSRange(location: position, length: 0))
        }
        reposition()
        scrollToVisible(bounds)
        window?.makeFirstResponder(input)
    }

    func close(refocus: Bool = true) {
        let editor = superview as? OutlineEditor
        removeFromSuperview()
        if refocus, let editor { editor.window?.makeFirstResponder(editor) }
    }

    // TextKit can still be installing a replacement tree during the notification.
    @objc private func textChanged() {
        DispatchQueue.main.async { [weak self] in self?.reposition() }
    }

    @objc func reposition() {
        guard let editor = superview as? OutlineEditor else { return }
        let area = editor.visibleRect.insetBy(dx: 4, dy: 4)
        guard area.width > 16, area.height > 0 else { return }
        let width = min(area.width, 360)
        let size = NSSize(width: width, height: height(width - 16) + 16)
        var origin = frame.origin
        if let position, let rect = editor.attachmentFrame(at: position) ?? editor.presenceCaret(at: position) {
            origin.x = min(max(area.minX, rect.minX), area.maxX - width)
            let below = rect.maxY + 4
            let above = rect.minY - size.height - 4
            origin.y = below + size.height <= area.maxY || above < area.minY ? below : above
            if rect.intersects(area) {
                origin.y = max(area.minY, min(origin.y, area.maxY - size.height))
            }
        }
        frame = NSRect(origin: origin, size: size).integral
        form.frame = bounds.insetBy(dx: 8, dy: 8)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}
