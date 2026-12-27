import AppKit

final class ExplorerDivider: ExplorerHandle {
    var onResize: ((CGFloat?) -> Void)?
    var onResizeEnd: (() -> Void)?
    var onStep: ((CGFloat) -> Void)?
    var onEqualize: (() -> Void)?
    private var offset: CGFloat = 0
    private var lastY: CGFloat?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.splitter)
        setAccessibilityOrientation(.horizontal)
        setAccessibilityLabel("탐색기 패널 높이")
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
        setAccessibilityHelp("위아래 방향키로 한 행씩 조절하고 Return으로 반씩 나눕니다.")
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let active = hover || focused || origin != nil
        let height: CGFloat = active ? 3 : 1
        (active ? NSColor.controlAccentColor : NSColor.separatorColor).setFill()
        bounds.insetBy(dx: 0, dy: (bounds.height - height) / 2).fill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: max(0, (bounds.width - 24) / 2), dy: (bounds.height - 3) / 2),
                     xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHiddenOrHasHiddenAncestor else { return }
        if event.clickCount == 2 {
            onEqualize?()
            return
        }
        super.mouseDown(with: event)
        let center = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        offset = center.y - event.locationInWindow.y
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard origin != nil else { return }
        let y = event.locationInWindow.y + offset
        guard y != lastY else { return }
        lastY = y
        onResize?(y)
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        if lastY != nil { mouseDragged(with: event) }
        endTracking()
        needsDisplay = true
        if lastY != nil {
            lastY = nil
            onResizeEnd?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        guard origin != nil else { super.cancelOperation(sender); return }
        endTracking()
        needsDisplay = true
        if lastY != nil {
            lastY = nil
            onResize?(nil)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard !isHiddenOrHasHiddenAncestor,
              event.modifierFlags.intersection([.option, .control, .shift, .command]).isEmpty
        else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 36, 76: onEqualize?()
        case 125: onStep?(1)
        case 126: onStep?(-1)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool { adjust(by: 1) }
    override func accessibilityPerformDecrement() -> Bool { adjust(by: -1) }

    private func adjust(by step: CGFloat) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, let onStep else { return false }
        onStep(step)
        return true
    }
}
