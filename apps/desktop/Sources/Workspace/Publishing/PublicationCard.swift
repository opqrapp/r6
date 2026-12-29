import AppKit

/// Lay out each short page inside the same anchored popover.
final class PublicationCard: NSView {
    private let inset: CGFloat = 18
    private var y: CGFloat = 0
    private var width: CGFloat { bounds.width - 2 * inset }
    override var isFlipped: Bool { true }

    func start(wide: Bool) {
        subviews.forEach { $0.removeFromSuperview() }
        frame.size.width = wide ? 496 : 374
        y = inset
    }

    func finish() -> NSSize {
        frame.size.height = y + 10
        return frame.size
    }

    func add(_ view: NSView, height: CGFloat, gap: CGFloat = 8) {
        view.frame = NSRect(x: inset, y: y, width: width, height: height)
        addSubview(view)
        y += height + gap
    }

    func heading(_ message: String) {
        let field = NSTextField.r6Label(message)
        field.font = .r6Font(ofSize: 16, weight: .semibold)
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = message
        add(field, height: 22)
    }

    @discardableResult
    func note(_ message: String, color: NSColor = .secondaryLabelColor) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: message)
        field.font = .r6Font(ofSize: 12)
        field.textColor = color
        field.toolTip = message
        field.maximumNumberOfLines = 4
        let box = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        add(field, height: min(76, max(17, ceil(field.cell?.cellSize(forBounds: box).height ?? 17))))
        return field
    }

    func rule() {
        let line = NSBox()
        line.boxType = .separator
        y += 3
        add(line, height: 2, gap: 11)
    }

    func option(_ label: String, _ control: NSControl, width size: CGFloat) {
        let field = NSTextField.r6Label(label)
        field.font = .r6Font(ofSize: 13, weight: .medium)
        field.frame = NSRect(x: inset, y: y + 5, width: width - size - 8, height: 20)
        addSubview(field)
        control.setAccessibilityLabel(label)
        control.frame = NSRect(x: bounds.width - inset - size, y: y, width: size, height: 28)
        addSubview(control)
        y += 34
    }

    func actions(_ controls: NSButton...) {
        var right = bounds.width - inset
        for item in controls.reversed() {
            let size = max(64, ceil(item.fittingSize.width) + 8)
            item.frame = NSRect(x: right - size, y: y, width: size, height: 30)
            right = item.frame.minX - 6
        }
        for item in controls { addSubview(item) }
        y += 38
    }
}
