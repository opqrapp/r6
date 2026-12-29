import AppKit

private let clickKey = "r6.clickCaret"

extension OutlineEditor {
    override func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {
        // Let TextKit place the real caret and IME anchor immediately. Animate only its visual offset.
        let indicator = subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }
        let old = indicator?.layer?.position
        super.updateInsertionPointStateAndRestartTimer(restart)
        if let indicator, !indicator.isHidden, selectedRange().length == 0 {
            let caret = webLinkCaret(indicator.frame, at: selectedRange().location)
            if caret != indicator.frame { indicator.setFrameOrigin(caret.origin) }
        }
        if rowMotion != nil, old != indicator?.layer?.position || indicator?.isHidden != false || selectedRange().length > 0 {
            stopMotion()
        }
        guard let indicator, indicator.superview === self, let layer = indicator.layer, let old else { return }
        animateCaret(indicator, layer: layer, from: old)
    }

    func cancelCaretClick() {
        for indicator in subviews where indicator is NSTextInsertionIndicator {
            indicator.layer?.removeAnimation(forKey: clickKey)
        }
    }

    func finishCaretClick() {
        // TextKit can skip the insertion point update when the click leaves the caret in place.
        defer { placingCaretByClick = false }
        guard placingCaretByClick,
              let indicator = subviews.first(where: { $0 is NSTextInsertionIndicator && !$0.isHidden }),
              let layer = indicator.layer else { return }
        animateCaret(indicator, layer: layer, from: layer.position, finishingClick: true)
    }

    func animateCaret(_ indicator: NSView, layer: CALayer, from old: CGPoint, finishingClick: Bool = false) {
        let typing = composition.depth > 0
        let prefix = "r6.caret."
        let keys = layer.animationKeys() ?? []
        let active = keys.filter { $0.hasPrefix(prefix) }
        let clicking = keys.contains(clickKey)
        let target = layer.position
        let offset = CGPoint(x: old.x - target.x, y: old.y - target.y)
        let event = NSApp.currentEvent
        let verticalKey = event?.type == .keyDown && (event?.specialKey == .upArrow || event?.specialKey == .downArrow)
        let click = placingCaretByClick || event?.type == .leftMouseDown || event?.type == .leftMouseUp
        let acrossLines = abs(offset.y) > indicator.frame.height / 2
        let wrap = acrossLines && (typing || (!click && !verticalKey && abs(offset.x) > 48))
        guard !restoringTree, !isOutlineMode, !indicator.isHidden,
              window?.isKeyWindow == true, window?.firstResponder === self,
              selectedRanges.count == 1, selectedRange().length == 0, !hasMarkedText(),
              !wrap, event?.type != .leftMouseDragged, visibleRect.contains(old), visibleRect.contains(target),
              motionEnabled else {
            placingCaretByClick = false
            if clicking { layer.removeAnimation(forKey: clickKey) }
            for key in active { layer.removeAnimation(forKey: key) }
            return
        }
        if placingCaretByClick, target != old || finishingClick, !typing, layer.bounds.height > 0 {
            placingCaretByClick = false
            for key in active { layer.removeAnimation(forKey: key) }
            layer.add(clickStretch(height: layer.bounds.height, anchorY: layer.anchorPoint.y), forKey: clickKey)
            return
        }
        if clicking, target != old || typing || event?.type == .keyDown {
            layer.removeAnimation(forKey: clickKey)
        }
        guard target != old else { return }

        // Overlapping offsets preserve velocity during key repeat without queuing moves.
        let slide = CABasicAnimation(keyPath: "position")
        slide.isAdditive = true
        slide.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        slide.fillMode = .backwards
        slide.fromValue = offset
        slide.toValue = CGPoint.zero
        if typing {
            slide.duration = active.isEmpty ? 0.055 : 0.042
        } else {
            slide.duration = active.isEmpty ? min(0.125, 0.075 + hypot(offset.x, offset.y) / 5000) : 0.060
        }
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.24, 0.36, 1)
        layer.add(slide, forKey: prefix + String(slide.beginTime))
    }
}

private func clickStretch(height: CGFloat, anchorY: CGFloat) -> CAAnimationGroup {
    let peak: CGFloat = 1.2
    // Scale around the visual center without changing TextKit's own anchor or frame.
    let correction = CGPoint(x: 0, y: (anchorY - 0.5) * height * (peak - 1))
    let position = CAKeyframeAnimation(keyPath: "position")
    position.isAdditive = true
    position.values = [.zero, correction, correction, .zero] as [CGPoint]
    let stretch = CAKeyframeAnimation(keyPath: "transform.scale.y")
    stretch.values = [1, peak, peak, 1] as [CGFloat]

    // Stretch, hold, then return to the normal height.
    let group = CAAnimationGroup()
    group.duration = 0.300
    group.timingFunction = CAMediaTimingFunction(name: .linear)
    let times = [0.0, 0.100, 0.170, group.duration].map { NSNumber(value: $0 / group.duration) }
    let ease = CAMediaTimingFunction(name: .easeInEaseOut)
    for animation in [position, stretch] {
        animation.duration = group.duration
        animation.keyTimes = times
        animation.timingFunctions = Array(repeating: ease, count: 3)
    }
    group.animations = [position, stretch]
    return group
}
