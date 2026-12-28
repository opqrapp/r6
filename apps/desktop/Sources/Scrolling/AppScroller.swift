import AppKit

/// AppKit applies its own fade to both drawing hooks. Paint the knob outside them
/// so its timing can be independent of the system's overlay animation.
final class AppScroller: NSScroller {
    private let vertical: Bool
    private var thumb: ScrollThumb?
    private var custom: Bool { scrollerStyle == .overlay && !AppSettings.useSystemScrollbars }

    init(vertical: Bool) {
        self.vertical = vertical
        let size = vertical ? NSSize(width: 15, height: 100) : NSSize(width: 100, height: 15)
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { nil }

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnob() {
        if !custom { super.drawKnob() }
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        if !custom { super.drawKnobSlot(in: slotRect, highlight: flag) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        custom ? nil : super.hitTest(point)
    }

    override func testPart(_ point: NSPoint) -> NSScroller.Part {
        if custom, let thumb, !thumb.isHidden, thumb.alphaValue > 0,
           thumb.bounds.contains(thumb.convert(point, from: nil)) { return .knob }
        return super.testPart(point)
    }

    override func trackKnob(with event: NSEvent) {
        thumb?.beginDrag()
        super.trackKnob(with: event)
        thumb?.endDrag()
    }

    override var doubleValue: Double {
        didSet { positionThumb() }
    }

    override var knobProportion: CGFloat {
        didSet { positionThumb() }
    }

    override var isEnabled: Bool {
        didSet { if !isEnabled { dismiss() } }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        dismiss()
        super.viewWillMove(toSuperview: newSuperview)
    }

    func reveal(in scroll: NSScrollView) {
        guard custom, isEnabled, knobProportion < 1 else { return }
        if thumb == nil {
            let view = ScrollThumb(scroller: self, vertical: vertical)
            thumb = view
            scroll.addSubview(view, positioned: .above, relativeTo: nil)
        }
        positionThumb(revealing: true)
        thumb?.show()
    }

    func dismiss() {
        thumb?.removeFromSuperview()
        thumb = nil
    }

    func positionThumb(revealing: Bool = false) {
        guard let thumb, revealing || !thumb.isHidden, let parent = thumb.superview else { return }
        guard custom, isEnabled, knobProportion < 1 else { dismiss(); return }
        var knob = rect(for: .knob)
        guard !knob.isEmpty else { dismiss(); return }
        if vertical {
            knob.origin.x = bounds.minX
            knob.size.width = bounds.width
        } else {
            knob.origin.y = bounds.minY
            knob.size.height = bounds.height
        }
        let visible = convert(knob, to: parent)
        if thumb.frame != visible { thumb.frame = visible }
    }
}
