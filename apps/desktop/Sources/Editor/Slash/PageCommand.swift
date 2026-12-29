import AppKit

extension OutlineEditor {
    // Only a newly typed slash starts a command. Pasting or revisiting a path is literal.
    func pageCommandStart(in input: Any, replacing range: NSRange) -> Int? {
        guard onCreatePage != nil, let text = (input as? String) ?? (input as? NSAttributedString)?.string,
              text.hasPrefix("/"), canFollow, selectedRanges.count == 1 else { return nil }
        let caret = selectedRange()
        guard caret.length == 0, range.location == NSNotFound || range == caret else { return nil }
        return caret.location
    }

    private func pageCommandRange(at start: Int) -> NSRange? {
        let caret = selectedRange()
        guard isEditable, !isOutlineMode, canFollow, workspace != nil, onCreatePage != nil,
              selectedRanges.count == 1, caret.length == 0, caret.location > start,
              let text = textStorage?.mutableString, caret.location <= text.length else { return nil }
        let command = "/page"
        let range = NSRange(location: start, length: caret.location - start)
        guard range.length <= command.utf16.count, command.hasPrefix(text.substring(with: range).lowercased()),
              lines[line(at: start)].controls.style != .code else { return nil }
        if start > 0 {
            let before = NSRange(location: start - 1, length: 1)
            guard text.rangeOfCharacter(from: .whitespacesAndNewlines, range: before).location != NSNotFound else { return nil }
        }
        return range
    }

    func updatePageCommand(at start: Int) {
        guard pageCommandRange(at: start) != nil else {
            pageCommand = nil
            return
        }
        if pageCommand == nil {
            let button = PageCommandButton(at: start, in: self)
            pageCommand = button
            addSubview(button, positioned: .above, relativeTo: nil)
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: button.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        pageCommand?.reposition()
    }

    @discardableResult
    func performPageCommand() -> Bool {
        guard let button = pageCommand else { return false }
        pageCommand = nil
        guard let range = pageCommandRange(at: button.start), let onCreatePage else { return false }
        onCreatePage(range)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        clearWebLinkPreview()
        pendingReplacement = nil
        clearImageControls()
        cancelImagePaste("편집 위치가 바뀌어 이미지 붙여넣기를 취소했습니다.")
        dismissInputCommands()
        selectionTools?.schedule()
        return true
    }
}

/// The single choice stays inside the active pane and never takes focus from the text view.
final class PageCommandButton: WorkspaceButton {
    let start: Int
    override var acceptsFirstResponder: Bool { false }

    init(at start: Int, in editor: OutlineEditor) {
        self.start = start
        super.init(frame: NSRect(x: 0, y: 0, width: 186, height: 34))
        title = "새 페이지"
        setAccessibilityLabel(title)
        setAccessibilityHelp("Return을 눌러 새 페이지 제목을 입력하세요. Escape로 취소합니다.")
        isBordered = false
        image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.controlAccentColor]))
        target = self
        action = #selector(choose)
        if let clip = editor.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(reposition),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    required init?(coder: NSCoder) { nil }

    @objc private func choose() {
        (superview as? OutlineEditor)?.performPageCommand()
    }

    @objc func reposition() {
        guard let editor = superview as? OutlineEditor, editor.canFollow,
              let anchor = editor.presenceCaret(at: start) else { return }
        let area = editor.visibleRect.insetBy(dx: 4, dy: 4)
        guard area.intersects(anchor) else {
            editor.pageCommand = nil
            return
        }
        let below = anchor.maxY + 4
        let above = anchor.minY - 4 - frame.height
        let x = min(max(area.minX, anchor.minX), area.maxX - frame.width)
        let y = below + frame.height <= area.maxY ? below : max(area.minY, above)
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor.controlBackgroundColor.setFill()
        shape.fill()
        NSColor.controlAccentColor.withAlphaComponent(isHighlighted ? 0.20 : 0.09).setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.stroke()
        image?.draw(in: NSRect(x: 11, y: 8, width: 18, height: 18))
        title.draw(at: NSPoint(x: 36, y: 9), withAttributes: [
            .font: NSFont.r6Font(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor
        ])
        "/page  ↩".draw(at: NSPoint(x: 110, y: 9), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor
        ])
    }
}
