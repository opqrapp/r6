import AppKit

// Keep this short delay local to the completion ring, independent of other AppKit tooltips.
final class CompletionToolTip: NSView {
    private var pending: Task<Void, Never>?
    private var rowID: UInt64?
    private var anchor = NSRect.zero
    private var count = 0
    private var label = NSAttributedString(string: "")
    var text: String { label.string }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(in editor: OutlineEditor, for bullet: RowLayout?) {
        guard let bullet, let window = editor.window, window.isKeyWindow else {
            dismiss()
            return
        }
        let hidden = bullet.controls.hiddenCompletedChildCount
        assert(hidden > 0)
        if rowID == bullet.id, anchor == bullet.hoverCircle {
            if count != hidden {
                count = hidden
                if superview != nil { position(in: editor) }
            }
            return
        }

        dismiss()
        rowID = bullet.id
        anchor = bullet.hoverCircle
        count = hidden
        NotificationCenter.default.addObserver(self, selector: #selector(dismiss),
                                               name: NSWindow.didResignKeyNotification, object: window)
        let deadline = ContinuousClock.now + .milliseconds(200)
        pending = Task { [weak self, weak editor] in
            do { try await Task.sleep(until: deadline, tolerance: .zero, clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            guard let editor, let window = editor.window, window.isKeyWindow, editor.hidesCompletedRows,
                  self.anchor.intersection(editor.visibleRect).contains(
                    editor.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                  ) else {
                self.dismiss()
                return
            }
            self.position(in: editor)
            self.setAccessibilityElement(false)
            editor.addSubview(self, positioned: .above, relativeTo: nil)
        }
    }

    @objc private func dismiss() {
        guard rowID != nil else { return }
        pending?.cancel()
        pending = nil
        rowID = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        removeFromSuperview()
    }

    private func position(in editor: OutlineEditor) {
        label = NSAttributedString(string: "완료 항목 \(count)개 숨김", attributes: [
            .font: NSFont.r6Font(ofSize: 11, weight: .medium), .foregroundColor: NSColor.padoInk
        ])
        let size = label.size()
        let width = ceil(size.width) + 14, height = ceil(size.height) + 8
        let area = editor.visibleRect.insetBy(dx: 3, dy: 3)
        let x = max(area.minX, min(anchor.midX, area.maxX - width))
        let below = anchor.maxY + 4
        let y = below + height <= area.maxY ? below : max(area.minY, anchor.minY - height - 4)
        frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        NSColor.padoPopover.setFill()
        shape.fill()
        NSColor.padoSeparator.setStroke()
        shape.stroke()
        label.draw(at: NSPoint(x: 7, y: 4))
    }
}
