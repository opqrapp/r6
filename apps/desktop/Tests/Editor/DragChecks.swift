import AppKit

@MainActor
func checkRowDrag(in view: OutlineEditor) throws {
    guard let window = view.window else { preconditionFailure("드래그 시험 창이 없음") }
    let original = Data("""
    {"version":1,"rows":[{"id":1,"parent":0,"text":"A"},{"id":2,"parent":0,"text":"B"},
    {"id":3,"parent":2,"text":"C"},{"id":4,"parent":2,"text":"D"},{"id":5,"parent":0,"text":"E"}]}
    """.utf8)
    func row(_ id: UInt64) -> RowLayout {
        window.displayIfNeeded()
        guard let result = view.visibleRows().first(where: { $0.id == id }) else {
            preconditionFailure("행 \(id)의 드래그 위치를 찾지 못함")
        }
        return result
    }
    func handle(_ id: UInt64) -> NSPoint {
        let rect = row(id).handle
        return NSPoint(x: rect.midX, y: rect.midY)
    }
    func before(_ id: UInt64) -> NSPoint {
        let target = row(id)
        return NSPoint(x: target.handle.midX, y: target.top + 1)
    }
    func after(_ id: UInt64) -> NSPoint {
        let target = row(id)
        return NSPoint(x: target.handle.midX, y: target.handle.midY + 6)
    }
    func event(_ type: NSEvent.EventType, _ position: NSPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(position, to: nil),
                           modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                           clickCount: 1, pressure: 1)!
    }
    func updateCursor(at point: NSPoint) {
        let entry = NSEvent.enterExitEvent(with: .cursorUpdate, location: view.convert(point, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, trackingNumber: 0, userData: nil)!
        view.cursorUpdate(with: entry)
    }
    func checkTextEnd(_ target: RowLayout) {
        precondition(target.backButton == nil)
        let point = NSPoint(x: target.first.maxX + 13, y: target.first.midY)
        NSCursor.pointingHand.set()
        updateCursor(at: point)
        precondition(NSCursor.current === NSCursor.iBeam, "행 끝에서 본문 커서가 복원되지 않음")
        view.mouseMoved(with: event(.mouseMoved, point))
        precondition(NSCursor.current === NSCursor.iBeam && view.hoveredRow == nil)

        let focus = view.focusID
        let end = NSMaxRange(view.textRange(target.index...target.index))
        // Create events in timestamp order, but queue mouseUp before NSTextView starts tracking.
        let mode = ProcessInfo.processInfo.environment["PROBE"] ?? "base"
        let w = window as! CaretWindow
        if mode == "drain" { NSApp.discardEvents(matching: [.leftMouseDragged, .leftMouseUp], before: nil) }
        if mode == "peek" {
            let peek = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantPast, inMode: .eventTracking, dequeue: false)
            print("peek", peek?.type.rawValue ?? 0, peek?.locationInWindow ?? .zero)
        }
        if mode == "hit" { print("hit", view.characterIndexForInsertion(at: point)) }
        if mode == "loop" { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if mode == "reset" { view.setSelectedRange(view.selectedRange()) }
        let down = event(.leftMouseDown, point)
        let up = event(.leftMouseUp, point)
        if mode == "location" { w.fakeLocation = down.locationInWindow }
        if mode == "fake" { w.release = up }
        if mode == "observe" {
            _ = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { e in
                print("monitored", e.type.rawValue, e.locationInWindow)
                return e
            }
        }
        NSApp.postEvent(up, atStart: true)
        switch mode {
        case "dispatch":
            NSApp.postEvent(down, atStart: true)
            let d = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast, inMode: .default, dequeue: true)!
            NSApp.sendEvent(d)
        case "window": window.sendEvent(down)
        case "app": NSApp.sendEvent(down)
        case "dragged":
            NSApp.postEvent(event(.leftMouseDragged, point), atStart: true)
            view.mouseDown(with: down)
        default: view.mouseDown(with: down)
        }
        print("RESULT", mode, target.id, down.locationInWindow, view.selectedRange(), "expected", end, view.focusID == focus)
        if view.selectedRange() != NSRange(location: end, length: 0) { exit(5) }
        w.fakeLocation = nil
        if w.release != nil { w.release = nil }
        precondition(view.focusID == focus && view.selectedRange() == NSRange(location: end, length: 0))
    }
    func click(_ point: NSPoint, releaseAt end: NSPoint? = nil) {
        view.mouseDown(with: event(.leftMouseDown, point))
        if let end { view.mouseDragged(with: event(.leftMouseDragged, end)) }
        view.mouseUp(with: event(.leftMouseUp, end ?? point))
    }
    func checkHand(at point: NSPoint) {
        updateCursor(at: point)
        precondition(NSCursor.current === NSCursor.pointingHand, "진입 시 손 모양 커서가 아님 \(point)")
        NSCursor.iBeam.set()
        view.mouseMoved(with: event(.mouseMoved, point))
        precondition(NSCursor.current === NSCursor.pointingHand, "이동 시 손 모양 커서가 아님 \(point)")
    }
    func clickBack(_ target: RowLayout) {
        guard let button = target.backButton else { preconditionFailure("집중한 행에 복귀 버튼이 없음") }
        precondition(target.index == 0 && button.minX > target.first.maxX)
        let point = NSPoint(x: button.midX, y: button.midY)
        checkHand(at: point)
        precondition(view.hoveredRow == nil)
        click(point)
    }
    func drag(_ id: UInt64, to point: NSPoint, flags: NSEvent.ModifierFlags = [], cancel: Bool = false,
              marker: NSPoint? = nil, hold: Bool = false) {
        view.mouseDown(with: event(.leftMouseDown, handle(id), flags))
        let release = event(.leftMouseUp, point, flags)
        view.mouseDragged(with: event(.leftMouseDragged, point, flags))
        if hold { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.20)) }
        if let marker {
            guard let line = view.layer?.sublayers?.first(where: { $0.name == "r6.drop" }) as? CAShapeLayer else {
                preconditionFailure("행 삽입선이 없음")
            }
            precondition(line.frame.minX + 4 == marker.x && line.frame.midY == marker.y && line.path != nil)
        }
        if cancel {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil,
                                                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                isARepeat: false, keyCode: 53)!)
        }
        view.mouseUp(with: release)
        precondition(view.layer?.sublayers?.contains(where: { $0.name == "r6.drop" }) != true)
    }
    func unchanged(_ visible: String = "A\nB\nC\nD\nE", line: UInt = #line) throws {
        try view.verifySaved(original)
        precondition(view.string == visible && window.undoManager?.canUndo == false, "line \(line)")
    }
    func moved(_ ids: [UInt64], _ depths: [Int], _ visible: String, line: UInt = #line) throws {
        let saved = try view.fileData()
        let rows = try Outline(data: saved).rows
        precondition(rows.map(\.id) == ids && rows.map(\.depth) == depths, "line \(line), rows \(rows)")
        precondition(view.string == visible, "line \(line), view \(view.string.debugDescription)")
        view.undo(nil)
        try view.verifySaved(original)
        precondition(window.undoManager?.canUndo == false)
        view.redo(nil)
        try view.verifySaved(saved)
        precondition(view.string == visible)
    }

    try view.load(original)
    drag(2, to: handle(3))
    try unchanged()
    drag(2, to: before(2))
    try unchanged()
    drag(2, to: before(1), cancel: true)
    try unchanged()
    precondition(!view.isOutlineMode)
    drag(2, to: before(1), flags: .control)
    try unchanged()
    drag(2, to: NSPoint(x: view.bounds.maxX + 20, y: handle(1).y))
    try unchanged()

    // The pressed handle determines the branch even when other rows are selected.
    view.setSelectedRange(NSRange(location: 2, length: 3))
    view.mouseMoved(with: event(.mouseMoved, handle(5)))
    precondition(view.hoveredRow?.handle == row(5).handle)
    let text = row(5).first
    view.mouseMoved(with: event(.mouseMoved, NSPoint(x: text.midX, y: text.midY)))
    precondition(view.hoveredRow?.handle == nil)
    precondition(!view.isOutlineMode && view.selectedRange() == NSRange(location: 2, length: 3))
    drag(5, to: before(1))
    try moved([5, 1, 2, 3, 4], [0, 0, 0, 1, 1], "E\nA\nB\nC\nD")
    try view.load(original)
    drag(2, to: after(5))
    try moved([1, 5, 2, 3, 4], [0, 0, 0, 1, 1], "A\nE\nB\nC\nD")
    try view.load(original)
    drag(5, to: after(2), marker: NSPoint(x: row(3).first.minX - 3, y: row(2).bottom))
    try moved([1, 2, 5, 3, 4], [0, 0, 1, 1, 1], "A\nB\nE\nC\nD")
    try view.load(original)
    drag(2, to: after(5), flags: .option)
    try moved([1, 2, 3, 4, 5, 6, 7, 8], [0, 0, 1, 1, 0, 0, 1, 1], "A\nB\nC\nD\nE\nB\nC\nD")

    // The lower half of the last child and upper half of the next root differ in depth.
    try view.load(original)
    drag(1, to: NSPoint(x: 200, y: after(4).y))
    try moved([2, 3, 4, 1, 5], [0, 1, 1, 1, 0], "B\nC\nD\nA\nE")
    try view.load(original)
    drag(1, to: NSPoint(x: 200, y: before(5).y))
    try moved([2, 3, 4, 1, 5], [0, 1, 1, 0, 0], "B\nC\nD\nA\nE")

    // Only the grabbed branch travels. The selection follows its original endpoints.
    for first in [true, false] {
        try view.load(original)
        view.setSelectedRange(NSRange(location: 2, length: 7))
        view.toggleOutlineMode(nil)
        precondition(view.selectedLines == 1...4)
        if first {
            drag(2, to: before(1))
            try moved([2, 3, 4, 1, 5], [0, 1, 1, 0, 0], "B\nC\nD\nA\nE")
            precondition(view.isOutlineMode && view.selectedLines == 0...4)
        } else {
            drag(5, to: before(2))
            try moved([1, 5, 2, 3, 4], [0, 0, 0, 1, 1], "A\nE\nB\nC\nD")
            precondition(view.isOutlineMode && view.selectedLines == 2...2)
        }
    }

    // Crossing the two selection boundaries leaves only the rows between them selected.
    for upwards in [false, true] {
        try view.load(original)
        view.setSelectedRange(NSRange(location: upwards ? 8 : 6, length: 0))
        view.toggleOutlineMode(nil)
        if upwards { view.moveUpAndModifySelection(nil) } else { view.moveDownAndModifySelection(nil) }
        precondition(view.selectedLines == 3...4)
        drag(5, to: before(2))
        try moved([1, 5, 2, 3, 4], [0, 0, 0, 1, 1], "A\nE\nB\nC\nD")
        precondition(view.selectedLines == 2...3)
        if upwards {
            view.moveDownAndModifySelection(nil)
            precondition(view.selectedLines == 2...4)
        } else {
            view.moveUpAndModifySelection(nil)
            precondition(view.selectedLines == 1...3)
        }
    }

    try view.load(original)
    view.setSelectedRanges([NSRange(location: 2, length: 1), NSRange(location: 8, length: 1)].map(NSValue.init(range:)),
                           affinity: .downstream, stillSelecting: false)
    drag(5, to: before(1))
    try moved([5, 1, 2, 3, 4], [0, 0, 0, 1, 1], "E\nA\nB\nC\nD")
    precondition(view.selectedLineGroups == [0...0, 2...2])

    try view.load(original)
    let parent = handle(2)
    let symbol = NSPoint(x: parent.x - 15, y: parent.y)
    checkTextEnd(row(1))
    for visible in ["A\nB\nE", "A\nB\nC\nD\nE"] {
        let target = row(2)
        checkTextEnd(target)
        for point in [handle(5), parent, symbol] {
            checkHand(at: point)
            updateCursor(at: NSPoint(x: target.first.midX, y: target.first.midY))
            precondition(NSCursor.current === NSCursor.iBeam, "본문 커서가 복원되지 않음")
        }
        for point in [parent, NSPoint(x: target.handle.minX, y: parent.y), symbol] {
            view.mouseMoved(with: event(.mouseMoved, point))
            precondition(view.hoveredRow?.handle == target.handle)
        }
        click(symbol)
        try unchanged(visible)
    }

    // Seven points of movement can cross the boundary without changing the pressed control.
    let bulletEdge = NSPoint(x: parent.x - 8, y: parent.y)
    click(symbol, releaseAt: bulletEdge)
    try unchanged("A\nB\nE")
    click(bulletEdge, releaseAt: symbol)
    try unchanged("B\nC\nD")
    checkTextEnd(row(3))
    click(handle(2))
    try unchanged("B")
    precondition(row(2).backButton != nil)
    click(handle(2))
    try unchanged("B\nC\nD")
    click(handle(3))
    try unchanged("C")
    view.mouseMoved(with: event(.mouseMoved, handle(3)))
    precondition(view.hoveredRow == nil)
    clickBack(row(3))
    try unchanged("B\nC\nD")
    clickBack(row(2))
    try unchanged("A\nB\nE")
    precondition(row(2).backButton == nil)

    // Once a drag begins, returning to the bullet must not turn it back into a click.
    view.mouseDown(with: event(.leftMouseDown, parent))
    view.mouseDragged(with: event(.leftMouseDragged, bulletEdge))
    view.mouseUp(with: event(.leftMouseUp, parent))
    try unchanged("A\nB\nE")
    drag(2, to: after(5), flags: .option)
    try moved([1, 2, 3, 4, 5, 6, 7, 8], [0, 0, 1, 1, 0, 0, 1, 1], "A\nB\nE\nB")
    view.undo(nil)
    try unchanged("A\nB\nE")
    drag(1, to: after(2))
    try moved([2, 3, 4, 1, 5], [0, 1, 1, 0, 0], "B\nA\nE")
    view.undo(nil)
    try unchanged("A\nB\nE")
    drag(2, to: after(5))
    try moved([1, 5, 2, 3, 4], [0, 0, 0, 1, 1], "A\nE\nB")

    try view.load(original)
    view.setSelectedRange(NSRange(location: 2, length: 0))
    view.focusInRow(nil)
    drag(3, to: before(2))
    try unchanged("B\nC\nD")
    drag(2, to: handle(4))
    try unchanged("B\nC\nD")
    drag(4, to: before(3))
    try moved([1, 2, 4, 3, 5], [0, 0, 1, 1, 0], "B\nD\nC")

    // Finishing an IME composition inserts a row before the pressed handle.
    try view.load(original)
    view.setMarkedText("한\n글", selectedRange: NSRange(location: 3, length: 0), replacementRange: here)
    let selection = view.selectedRange()
    view.mouseMoved(with: event(.mouseMoved, handle(2)))
    precondition(view.hoveredRow?.handle == row(2).handle)
    precondition(view.hasMarkedText() && view.selectedRange() == selection)
    drag(2, to: before(1))
    precondition(!view.hasMarkedText() && view.string == "B\nC\nD\n한\n글A\nE")
    view.undo(nil)
    precondition(view.string == "한\n글A\nB\nC\nD\nE")
    view.undo(nil)
    try unchanged()

    // Holding the handle near the viewport edge continues to scroll without more mouse events.
    let scroll = NSScrollView(frame: view.frame)
    window.contentView = scroll
    scroll.documentView = view
    window.makeFirstResponder(view)
    let rows = (1...50).map { ["id": $0, "parent": 0, "text": String($0)] as [String: Any] }
    let long = try JSONSerialization.data(withJSONObject: ["version": 1, "rows": rows])
    try view.load(long)
    window.displayIfNeeded()
    let bottom = view.visibleRect.maxY
    drag(2, to: NSPoint(x: 200, y: bottom - 2), hold: true)
    precondition(view.visibleRect.maxY > bottom)
    let reordered = try Outline(data: view.fileData()).rows
    precondition(reordered[1].id == 3 && reordered.map(\.id).sorted() == Array(1...50))
    view.undo(nil)
    try view.verifySaved(long)
    print("점 클릭으로 집중, 기호로 접기·펼치기, 가지 이동·복사와 취소, 접기와 집중 상태의 드래그 검사 통과")
}
