import AppKit

// Exercise AppKit's focus path without taking keyboard focus from the user's window.
final class CaretWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }

    // A queued mouseUp can change coordinates when AppKit positions the window on its first event.
    var pendingMouseUp: NSEvent?

    override func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?,
                            inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        guard mask.contains(.leftMouseUp), let release = pendingMouseUp else {
            return super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: dequeue)
        }
        if dequeue { pendingMouseUp = nil }
        return release
    }
}

@MainActor
func checkCaret() throws {
    let frame = NSRect(x: 0, y: 0, width: 600, height: 300)
    let window = CaretWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    let view = OutlineEditor(frame: frame)
    view.allowsMotion = editor.allowsMotion
    window.contentView = view
    window.makeFirstResponder(view)
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    view.insertText("한글을 부드럽게\n목요일 발송", replacementRange: here)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    window.displayIfNeeded()

    guard let caret = view.subviews.first(where: { $0 is NSTextInsertionIndicator }),
          let layer = caret.layer else { preconditionFailure("TextKit 삽입점을 찾지 못함") }
    func slides() -> Int {
        layer.animationKeys()?.filter { $0.hasPrefix("r6.caret.") }.count ?? 0
    }
    func anchor() -> NSRect {
        let rect = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        return view.convert(window.convertFromScreen(rect), from: nil)
    }
    let motion = view.motionEnabled
    let original = try view.fileData()
    let start = layer.position
    view.moveRight(nil)
    precondition(view.selectedRange().location == 1 && layer.position.x > start.x)
    precondition(abs(anchor().minX - layer.position.x) < 1)
    precondition(slides() == (motion ? 1 : 0))
    view.moveRight(nil)
    precondition(slides() == (motion ? 2 : 0))
    view.moveLeft(nil)
    precondition(view.selectedRange().location == 1)
    let firstLine = anchor()
    view.moveDown(nil)
    precondition(anchor().minY > firstLine.minY && (slides() > 0) == motion)
    view.moveUp(nil)
    precondition(anchor() == firstLine)
    try view.verifySaved(original)

    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(slides() == 0)
    let marked = anchor()
    view.setMarkedText("소", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    view.insertText("송", replacementRange: here)
    precondition(anchor() == marked && slides() == 0)
    view.moveLeft(nil)
    view.moveRight(nil)
    precondition(anchor() == marked)
    view.selectAll(nil)
    precondition(slides() == 0)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.moveToEndOfLine(nil)
    view.moveRight(nil)
    precondition(slides() == 0 && anchor().minY > marked.minY)
    view.insertTab(nil)
    precondition(slides() == 0)
    let rows = view.visibleRows()
    precondition(rows.count == 2 && rows[0].parent && !rows[1].parent)
    precondition(rows[1].handle.midX == rows[0].handle.midX + 24)
    let indented = anchor()
    precondition(abs(indented.minY - caret.frame.minY) < 1)
    view.insertText("A", replacementRange: here)
    precondition(slides() == (motion ? 1 : 0))
    let typed = anchor()
    let range = view.selectedRange()
    precondition(typed.minY == indented.minY)
    try view.load(view.fileData())
    view.setSelectedRange(range)
    window.displayIfNeeded()
    precondition(anchor() == typed)
    try view.load(original)
    checkCaretClicks(in: view, window: window, layer: layer)
    try checkWrappedFocus(in: view)
    try checkRowMotion(in: view, caret: layer)
    try checkCompletedTasks(in: view)
    try checkEmptyRows(in: view)
    try checkRowDrag(in: view)
    window.makeFirstResponder(nil)
    precondition(slides() == 0)
    try checkFocusMotion(in: window)
    print("커서 연속 이동, 조합·확정 위치, 선택과 줄 경계 검사 통과")
}

@MainActor
private func checkWrappedFocus(in view: OutlineEditor) throws {
    try view.load(Outline().data())
    view.insertText(String(repeating: "견적 검토 ", count: 12), replacementRange: here)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.moveToEndOfLine(nil)
    let wrap = view.selectedRange()
    for side in [NSSelectionAffinity.upstream, .downstream] {
        view.setSelectedRange(wrap, affinity: side, stillSelecting: false)
        view.focusInRow(nil)
        view.focusOutRow(nil)
        precondition(view.selectedRange() == wrap && view.selectionAffinity == side)
    }
    view.focusInRow(nil)
    view.window?.displayIfNeeded()
    let row = view.visibleRows().first!
    precondition(row.focused && row.first.midY < row.last.midY)

    view.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    view.setMarkedText("가\n끝", selectedRange: NSRange(location: 3, length: 0), replacementRange: here)
    view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let rows = view.visibleRows()
    precondition(view.hasMarkedText() && rows.count > 1 && view.focusID == row.id)
    precondition(rows.allSatisfy { $0.id == row.id })
    view.unmarkText()
}

@MainActor
private func checkEmptyRows(in view: OutlineEditor) throws {
    var normalBullet: NSColor?
    func checkBullets(_ depths: [Int], collapsedRow: Int? = nil) {
        view.stopMotion()
        view.window?.displayIfNeeded()
        view.setHoveredRow(nil)
        let rows = view.visibleRows()
        precondition(rows.map(\.depth) == depths)
        for row in rows {
            precondition(row.handle.midX == rows[0].handle.midX + 24 * CGFloat(row.depth), "행 \(row.index) 글머리표 들여쓰기 오류")
            let rect = row.handle.integral
            let image = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: image)
            let x = image.pixelsWide / 2, y = image.pixelsHigh / 2
            let background = image.colorAt(x: 1, y: 1)
            let bullet = image.colorAt(x: x, y: y)!
            precondition(bullet != background, "행 \(row.index) 글머리표 누락")
            // The center of a plus or minus is painted too. Sample inside the circle off both axes.
            let scale = CGFloat(image.pixelsWide) / rect.width
            let offset = Int(1.5 * scale)
            let diagonal = image.colorAt(x: x + offset, y: y + offset)
            precondition(diagonal != background)
            // Without hover the ring occupies only the outer 2pt of the 18pt circle.
            let centerX = row.handle.midX - rect.minX
            func sampleX(_ radius: CGFloat) -> Int { Int((centerX + radius) * scale) }
            let insideRing = image.colorAt(x: sampleX(5), y: y)
            let ring = image.colorAt(x: sampleX(8), y: y)
            let outsideRing = image.colorAt(x: sampleX(10), y: y)
            precondition(insideRing == background && outsideRing == background)
            if row.index == collapsedRow {
                precondition(bullet != normalBullet, "접힌 행의 글머리표 색이 바뀌지 않음")
                guard let ring, ring != background else { preconditionFailure("접힌 행의 고리 누락") }
                precondition(ring.usingColorSpace(.sRGB)!.saturationComponent < 0.15, "접힘 고리에 색이 들어감")
            } else if row.controls.hasHiddenCompletedChildren {
                var hasDash = false, hasGap = false
                for step in 0..<72 {
                    let angle = CGFloat(step) * .pi / 36
                    let sampleY = Int(CGFloat(y) + 8 * sin(angle) * scale)
                    guard let color = image.colorAt(x: sampleX(8 * cos(angle)), y: sampleY) else {
                        preconditionFailure("점선 고리의 색상을 읽지 못함")
                    }
                    if color == background { hasGap = true } else { hasDash = true }
                }
                precondition(bullet == normalBullet && hasDash && hasGap, "숨겨진 자식의 점선 고리 누락")
            } else {
                if normalBullet == nil { normalBullet = bullet }
                precondition(bullet == normalBullet, "기본 글머리표 색이 복원되지 않음")
                precondition(ring == background, "행 \(row.index)에 불필요한 접힘 표시")
            }
            if row.parent {
                let sign = CGPoint(x: row.handle.midX - 15, y: row.handle.midY)
                precondition((row.grip(at: sign) == .disclosure) == !row.controls.allChildrenHidden)
            }
        }
    }
    try view.load(Outline().data())
    checkBullets([0])
    view.insertText("결정", replacementRange: here)
    view.insertNewline(nil)
    checkBullets([0, 0])
    view.insertTab(nil)
    checkBullets([0, 1])
    view.insertNewline(nil)
    checkBullets([0, 1, 1])
    view.insertText("오전", replacementRange: here)
    view.fold(true, at: 0)
    checkBullets([0], collapsedRow: 0)
    view.fold(false, at: 0)
    checkBullets([0, 1, 1])
    view.focus(on: 0)
    checkBullets([0, 1, 1])
    view.focus(on: 2)
    checkBullets([0])

    view.goHome(nil)
    view.changeStyle(.checked, at: 1)
    view.setHidesCompletedRows(true)
    checkBullets([0, 1])
    view.changeStyle(.checked, at: 2)
    checkBullets([0])
    view.fold(false, at: 0)
    checkBullets([0])
    view.setHidesCompletedRows(false)
    checkBullets([0, 1, 1])
}

@MainActor
private func checkRowMotion(in view: OutlineEditor, caret: CALayer) throws {
    let data = Data(#"{"version":1,"rows":[{"id":1,"parent":0,"text":"보류"},{"id":2,"parent":0,"text":"결정"},{"id":3,"parent":2,"text":"목요일 발송"},{"id":4,"parent":0,"text":"다음 주"}]}"#.utf8)
    try view.load(data)
    view.setSelectedRange(NSRange(location: 4, length: 0))
    view.window?.displayIfNeeded()
    func surface() -> CALayer? { view.layer?.sublayers?.first { $0.name == "r6.rows" } }
    func animation(_ layer: CALayer?) -> CABasicAnimation? {
        layer?.animation(forKey: "r6.branch") as? CABasicAnimation
    }
    func row(_ id: Int) -> CALayer? {
        surface()?.sublayers?.first { $0.name == "row.\(id)" }
    }
    let reduced = !view.motionEnabled
    view.toggleOutlineMode(nil)
    view.moveRowUp(nil)
    precondition(view.string == "결정\n목요일 발송\n보류\n다음 주" && view.selectedRange().location == 1)
    if reduced {
        precondition(surface() == nil && animation(caret) == nil)
    } else {
        guard let title = animation(row(2)), let child = animation(row(3)),
              let offset = title.fromValue as? CGPoint else { preconditionFailure("행 이동 효과 누락") }
        precondition(offset.y > 0 && offset == child.fromValue as? CGPoint)
        precondition(title.beginTime == child.beginTime && title.duration == child.duration)
    }
    view.toggleOutlineMode(nil)
    view.collapseRow(nil)
    precondition(view.string == "결정\n보류\n다음 주")
    if !reduced { precondition((animation(row(1))?.fromValue as? CGPoint)?.y ?? 0 > 0) }
    view.expandRow(nil)
    precondition(view.string == "결정\n목요일 발송\n보류\n다음 주")
    // Text mode has a live caret and moves the whole branch when folded.
    view.collapseRow(nil)
    view.moveRowDown(nil)
    try view.verifySaved(data)
    if !reduced {
        guard let title = animation(row(2)), let cursor = animation(caret),
              let offset = title.fromValue as? CGPoint else { preconditionFailure("행 이동 중 커서 효과 누락") }
        precondition(offset.y < 0 && offset == cursor.fromValue as? CGPoint)
        precondition(title.beginTime == cursor.beginTime && title.duration == cursor.duration)
    }
    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(view.hasMarkedText() && surface() == nil && animation(caret) == nil)
    view.insertText("송", replacementRange: here)
    view.expandRow(nil)
    precondition(view.string == "보류\n결송정\n목요일 발송\n다음 주")
    print("가지·커서 동기화, 접기와 즉시 펼치기, 이동 중 한글 입력 통과")

    // Reversing before the first frame can leave the caret exactly at its next destination.
    // Step both the rows and the caret through the same intermediate frame before each edit.
    let host = view.layer!
    let speed = host.speed, offset = host.timeOffset
    host.timeOffset = host.convertTime(CACurrentMediaTime(), from: nil)
    host.speed = 0
    defer {
        host.speed = speed
        host.timeOffset = offset
    }

    func checkLineBreak(down: Bool, below: Int, _ edit: () -> Void) {
        host.timeOffset += 0.050
        CATransaction.flush()
        let start = (caret.presentation() ?? caret).position
        edit()
        if reduced {
            precondition(surface() == nil && animation(caret) == nil)
            return
        }
        guard let sibling = animation(row(below)), let cursor = animation(caret),
              let delta = sibling.fromValue as? CGPoint, let from = cursor.fromValue as? CGPoint else {
            preconditionFailure("줄 편집 중 아래 행 또는 커서 애니메이션 누락")
        }
        precondition(down ? delta.y < 0 : delta.y > 0)
        precondition(abs(caret.position.x + from.x - start.x) < 1 && abs(caret.position.y + from.y - start.y) < 1)
        precondition(sibling.beginTime == cursor.beginTime && sibling.duration == cursor.duration)
        precondition(view.layer?.sublayers?.filter { $0.name == "r6.rows" }.count == 1)
    }
    try view.load(data)
    view.moveToEndOfLine(nil)
    checkLineBreak(down: true, below: 2) { view.insertNewline(nil) }
    precondition(view.string.hasPrefix("보류\n\n결정") && view.selectedRange().location == 3)
    checkLineBreak(down: false, below: 2) { view.deleteBackward(nil) }
    try view.verifySaved(data)
    view.moveLeft(nil)
    checkLineBreak(down: true, below: 2) { view.insertNewline(nil) }
    precondition(view.string.hasPrefix("보\n류\n결정"))
    checkLineBreak(down: false, below: 2) { view.deleteBackward(nil) }
    try view.verifySaved(data)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    checkLineBreak(down: true, below: 1) { view.insertNewline(nil) }
    precondition(view.string.hasPrefix("\n보류") && view.selectedRange().location == 1)
    checkLineBreak(down: false, below: 2) { view.undo(nil) }
    view.setSelectedRange(NSRange(location: 5, length: 0))
    checkLineBreak(down: true, below: 3) { view.insertNewline(nil) }
    precondition(view.visibleRows()[2].depth == 1)
    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(view.hasMarkedText() && surface() == nil && animation(caret) == nil)
    view.insertText("송", replacementRange: here)
    precondition(view.string == "보류\n결정\n송\n목요일 발송\n다음 주")
    view.deleteBackward(nil)
    precondition(surface() == nil)
    print("행 생성·삭제와 커서 동기화, 첫머리 삽입, 실행 취소, 새 자식 한글 입력 통과")
}
