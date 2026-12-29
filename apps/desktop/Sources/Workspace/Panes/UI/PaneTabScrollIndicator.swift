import AppKit

/// The top of the tab strip remains available for dragging the window.
final class PaneTabScrollIndicator: NSView {
    private var thumb = CGRect.zero
    private var fade = ScrollbarFade()
    private var timer: Timer?
    private var track: CGRect { CGRect(x: 0, y: 1, width: bounds.width, height: 2) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(visible: Range<Int>, total: Int) {
        guard !visible.isEmpty, visible.lowerBound >= 0, visible.upperBound <= total,
              visible.count < total, track.width > 0 else { dismiss(); return }
        let width = min(track.width, max(16, track.width * CGFloat(visible.count) / CGFloat(total)))
        // Compute travel after clamping the width so the thumb reaches both ends.
        let progress = CGFloat(visible.lowerBound) / CGFloat(total - visible.count)
        thumb = CGRect(x: (track.width - width) * progress, y: track.minY, width: width, height: track.height)
        assert((0...1).contains(progress) && thumb.width <= track.width)
        needsDisplay = true
        let now = CACurrentMediaTime()
        fade.show(at: now, pinned: false)
        render(at: now)
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        fade = ScrollbarFade()
        isHidden = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { dismiss() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func draw(_ dirtyRect: NSRect) {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        NSColor.labelColor.withAlphaComponent(contrast ? 0.25 : 0.12).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1).fill()
        NSColor.labelColor.withAlphaComponent(contrast ? 1 : 0.55).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: 1, yRadius: 1).fill()
    }

    private func render(at time: TimeInterval) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = fade.opacity(at: time, reduceMotion: reduced)
        guard let delay = fade.nextUpdate(at: time, reduceMotion: reduced) else { dismiss(); return }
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
}
