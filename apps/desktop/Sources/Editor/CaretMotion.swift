import AppKit

extension OutlineEditor {
    func animateCaret(_ indicator: NSView, layer: CALayer, from old: CGPoint) {
        let typing = composition.depth > 0
        let prefix = "r6.caret."
        let active = layer.animationKeys()?.filter { $0.hasPrefix(prefix) } ?? []
        let target = layer.position
        let offset = CGPoint(x: old.x - target.x, y: old.y - target.y)
        let event = NSApp.currentEvent
        let verticalKey = event?.type == .keyDown && (event?.specialKey == .upArrow || event?.specialKey == .downArrow)
        let click = event?.type == .leftMouseDown || event?.type == .leftMouseUp
        let acrossLines = abs(offset.y) > indicator.frame.height / 2
        let wrap = acrossLines && (typing || (!click && !verticalKey && abs(offset.x) > 48))
        guard !restoringTree, !indicator.isHidden, window?.isKeyWindow == true, window?.firstResponder === self,
              selectedRanges.count == 1, selectedRange().length == 0, !hasMarkedText(),
              !wrap, event?.type != .leftMouseDragged, visibleRect.contains(old), visibleRect.contains(target),
              motionEnabled else {
            for key in active { layer.removeAnimation(forKey: key) }
            return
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
