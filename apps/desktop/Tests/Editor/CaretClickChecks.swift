import AppKit

@MainActor
func checkCaretClicks(in view: OutlineEditor, window: CaretWindow, layer: CALayer) {
    func effect() -> CAAnimationGroup? {
        layer.animation(forKey: "r6.clickCaret") as? CAAnimationGroup
    }

    func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    func clickEnd(of line: Int) {
        window.displayIfNeeded()
        let row = view.visibleRows().first { $0.index == line }!
        let point = NSPoint(x: row.first.maxX + 13, y: row.first.midY)
        let target = NSRange(location: NSMaxRange(view.textRange(line...line)), length: 0)
        let down = event(.leftMouseDown, at: point)
        window.pendingMouseUp = event(.leftMouseUp, at: point)
        view.mouseDown(with: down)
        precondition(window.pendingMouseUp == nil && view.selectedRange() == target)
        let rect = view.firstRect(forCharacterRange: target, actualRange: nil)
        let anchor = view.convert(window.convertFromScreen(rect), from: nil)
        precondition(abs(anchor.minX - layer.position.x) < 1 && abs(anchor.minY - layer.frame.minY) < 1)
        precondition((effect() != nil) == view.motionEnabled)
        precondition(layer.animationKeys()?.contains { $0.hasPrefix("r6.caret.") } != true)
    }

    clickEnd(of: 1)
    let first = effect()
    if let group = first {
        let tracks = group.animations?.compactMap { $0 as? CAKeyframeAnimation } ?? []
        guard let move = tracks.first(where: { $0.keyPath == "position" }),
              let offsets = move.values as? [CGPoint], offsets.count == 5,
              let height = tracks.first(where: { $0.keyPath == "transform.scale.y" }),
              let scales = height.values as? [NSNumber] else {
            preconditionFailure("클릭한 위치로 커서 이동 또는 높이 변화가 없음")
        }
        precondition(move.isAdditive && abs(group.duration - 0.420) < 0.0001)
        precondition(offsets[0] != .zero && offsets[1] == .zero && offsets[4] == .zero)
        let centerShift = layer.bounds.height * (0.5 - layer.anchorPoint.y) * 0.2
        precondition(offsets[2] == offsets[3] && offsets[2].x == 0 && abs(offsets[2].y + centerShift) < 0.001)
        for track in [move, height] {
            let times = track.keyTimes?.map { ($0.doubleValue * track.duration * 1000).rounded() }
            precondition(times == [0, 120, 220, 290, 420] && track.timingFunctions?.count == 4)
        }
        precondition(scales.map(\.doubleValue) == [1, 1, 1.2, 1.2, 1])
    }

    clickEnd(of: 0)
    precondition(first == nil || effect() !== first)
    view.insertText("A", replacementRange: here)
    precondition(effect() == nil && view.string.contains("A\n"))
    clickEnd(of: 1)
    let handle = view.visibleRows()[0].handle
    view.mouseDown(with: event(.leftMouseDown, at: NSPoint(x: handle.midX, y: handle.midY)))
    precondition(view.rowDrag != nil && effect() == nil)
    view.rowDrag = nil
    clickEnd(of: 0)
    view.setSelectedRange(view.textRange(1...1), affinity: .downstream, stillSelecting: true)
    precondition(effect() == nil)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    clickEnd(of: 1)
    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(view.hasMarkedText() && effect() == nil)
    view.unmarkText()

    let previous = view.allowsMotion
    defer { view.allowsMotion = previous }
    view.allowsMotion = false
    clickEnd(of: 0)
}
