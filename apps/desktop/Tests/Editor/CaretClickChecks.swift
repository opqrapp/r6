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

    func click(at point: NSPoint, expecting index: Int) {
        let target = NSRange(location: index, length: 0)
        let previous = effect()
        let down = event(.leftMouseDown, at: point)
        window.pendingMouseUp = event(.leftMouseUp, at: point)
        view.mouseDown(with: down)
        precondition(window.pendingMouseUp == nil && view.selectedRange() == target)
        let rect = view.firstRect(forCharacterRange: target, actualRange: nil)
        let anchor = view.convert(window.convertFromScreen(rect), from: nil)
        precondition(abs(anchor.minX - layer.position.x) < 1 && abs(anchor.minY - layer.frame.minY) < 1)
        let group = effect()
        precondition((group != nil) == view.motionEnabled)
        precondition(layer.animationKeys()?.contains { $0.hasPrefix("r6.caret.") } != true)
        if let group {
            precondition(group !== previous)
            checkStretch(group)
        }
    }

    func clickEnd(of line: Int) {
        window.displayIfNeeded()
        let row = view.visibleRows().first { $0.index == line }!
        let point = NSPoint(x: row.first.maxX + 13, y: row.first.midY)
        click(at: point, expecting: NSMaxRange(view.textRange(line...line)))
    }

    func clickBelowCenter(at index: Int) {
        window.displayIfNeeded()
        let rect = view.commentRect(for: NSRange(location: index, length: 1))!
        let pixel = 1 / window.backingScaleFactor
        let x = rect.minX + rect.width / 4
        let point = NSPoint(x: x, y: rect.midY + pixel)
        click(at: point, expecting: index)
        click(at: point, expecting: index)
        view.cancelCaretClick()
        click(at: NSPoint(x: x, y: rect.maxY - pixel), expecting: index)
    }

    func checkStretch(_ group: CAAnimationGroup) {
        let tracks = group.animations?.compactMap { $0 as? CAKeyframeAnimation } ?? []
        guard let position = tracks.first(where: { $0.keyPath == "position" }),
              let offsets = position.values as? [CGPoint], offsets.count == 4,
              let height = tracks.first(where: { $0.keyPath == "transform.scale.y" }),
              let scales = height.values as? [NSNumber] else {
            preconditionFailure("클릭한 커서의 중심 보정 또는 높이 변화가 없음")
        }
        precondition(position.isAdditive && abs(group.duration - 0.300) < 0.0001)
        precondition(offsets[0] == .zero && offsets[3] == .zero)
        let centerShift = layer.bounds.height * (0.5 - layer.anchorPoint.y) * 0.2
        precondition(offsets[1] == offsets[2] && offsets[1].x == 0 && abs(offsets[1].y + centerShift) < 0.001)
        for track in [position, height] {
            let times = track.keyTimes?.map { ($0.doubleValue * track.duration * 1000).rounded() }
            precondition(times == [0, 100, 170, 300] && track.timingFunctions?.count == 3)
        }
        precondition(scales.map(\.doubleValue) == [1, 1.2, 1.2, 1])
    }

    clickEnd(of: 1)
    clickBelowCenter(at: 1)
    clickBelowCenter(at: view.lines[1].start + 1)
    clickEnd(of: 0)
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
    clickEnd(of: 0)

    view.selectAll(nil)
    view.insertText(String(repeating: "가나다라마", count: 16), replacementRange: here)
    window.displayIfNeeded()
    let row = view.visibleRows()[0]
    precondition(row.first.midY < row.last.midY)
    let secondLine = row.fragment!.textLineFragments[1]
    clickBelowCenter(at: secondLine.characterRange.location + 1)
}
