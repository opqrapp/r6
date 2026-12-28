import AppKit

/// Visual and pointer area for one native scroller. The scroller owns all drags.
final class ScrollThumb: NSView {
    private weak var scroller: AppScroller?
    private let vertical: Bool
    private var fade = ScrollbarFade()
    private var timer: Timer?
    private var dragging = false

    init(scroller: AppScroller, vertical: Bool) {
        self.scroller = scroller
        self.vertical = vertical
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0
        setAccessibilityElement(false)
        let options: NSTrackingArea.Options = [.activeInActiveApp, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let width: CGFloat = fade.pinned ? 8 : 6
        let dx = vertical ? max(0, floor((bounds.width - width) / 2)) : 0
        let dy = vertical ? 0 : max(0, floor((bounds.height - width) / 2))
        let color = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.55)
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: dx, dy: dy), xRadius: 4, yRadius: 4).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue > 0 ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        scroller?.mouseDown(with: event)
    }

    // A stationary pointer that the knob scrolls under should not pin it.
    override func mouseMoved(with event: NSEvent) {
        if alphaValue > 0 && !fade.pinned { update(pinned: true) }
    }

    override func mouseExited(with event: NSEvent) {
        if !dragging && fade.pinned { update(pinned: false) }
    }

    func beginDrag() {
        dragging = true
        update(pinned: true)
    }

    func endDrag() {
        dragging = false
        guard let window else { return }
        update(pinned: bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    func show() { update(pinned: fade.pinned) }

    private func update(pinned: Bool) {
        let now = CACurrentMediaTime()
        if fade.pinned != pinned { needsDisplay = true }
        fade.show(at: now, pinned: pinned)
        render(at: now)
    }

    private func render(at time: TimeInterval) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let opacity = fade.opacity(at: time, reduceMotion: reduced)
        if alphaValue != opacity { alphaValue = opacity }
        guard let delay = fade.nextUpdate(at: time, reduceMotion: reduced) else {
            stopTimer()
            isHidden = opacity == 0
            return
        }
        if isHidden { isHidden = false }
        if timer == nil {
            let tick = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated { self.render(at: CACurrentMediaTime()) }
            }
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        }
        if delay > 0 { timer?.fireDate = Date(timeIntervalSinceNow: delay) }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { stopTimer() }
        super.viewWillMove(toSuperview: newSuperview)
    }
}
