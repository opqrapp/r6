import AppKit

// Keep the pointer fixed in window coordinates without moving the user's mouse.
private final class PointerWindow: NSWindow {
    var pointer = NSPoint(x: -1, y: -1)
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    override var isKeyWindow: Bool { true }
}

private final class PointerEditor: OutlineEditor {
    private(set) var handRects = 0

    override func addCursorRect(_ rect: NSRect, cursor: NSCursor) {
        if cursor === NSCursor.pointingHand { handRects += 1 }
        super.addCursorRect(rect, cursor: cursor)
    }
}

@MainActor
func checkPointerWhileScrolling() throws {
    let frame = NSRect(x: 0, y: 0, width: 540, height: 320)
    let window = PointerWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    let editor = PointerEditor(frame: frame)
    let scroll = editor.makeScrollView()
    window.contentView = scroll
    window.makeFirstResponder(editor)
    let previous = NSCursor.current
    defer { previous.set() }

    func checkHand(_ rect: NSRect, y: CGFloat? = nil, expected: Bool = true, line: UInt = #line) {
        window.pointer = editor.convert(NSPoint(x: rect.midX, y: y ?? rect.midY), to: nil)
        NSCursor.iBeam.set()
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: window.pointer, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
        editor.mouseMoved(with: event)
        precondition((NSCursor.current === NSCursor.pointingHand) == expected, "손 모양 커서 판정 오류, 줄 \(line)")
    }

    let styles: [RowStyle] = [.code, .unchecked, .checked, .code]
    try editor.loadWorkspace(styles.map { style in
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: style), .init(type: .text, text: "검토")])
    })
    scroll.layoutSubtreeIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let rows = editor.visibleRows()
    precondition(rows.count == styles.count)
    // The first header is in the top inset. The next one is in the preceding paragraph's gap.
    for row in [rows[0], rows[3]] {
        for button in [row.languageButton!, row.codeCopyButton!] {
            checkHand(button, y: button.minY + 1)
            checkHand(button, y: button.maxY - 1)
        }
    }
    checkHand(rows[1].taskButton!)
    editor.isEditable = false
    checkHand(rows[1].taskButton!, expected: false)
    checkHand(rows[0].languageButton!, expected: false)
    checkHand(rows[0].codeCopyButton!)
    editor.isEditable = true

    let start = editor.visibleRect.minY
    func scrollBy(_ delta: CGFloat) {
        editor.scroll(NSPoint(x: 0, y: start + delta))
        scroll.layoutSubtreeIfNeeded()
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        editor.resetCursorRects()
    }
    checkHand(rows[1].handle)
    precondition(editor.hoveredRow?.index == 1)
    scrollBy(rows[2].handle.midY - rows[1].handle.midY)
    precondition(editor.hoveredRow?.index == 2, "스크롤 뒤 정지한 포인터 아래의 행이 갱신되지 않음")
    scrollBy(rows[3].codeCopyButton!.midY - rows[1].handle.midY)
    precondition(editor.hoveredRow == nil && NSCursor.current === NSCursor.iBeam)
    scrollBy(0)
    precondition(editor.hoveredRow?.index == 1 && NSCursor.current === NSCursor.pointingHand)
    precondition(editor.handRects == 0, "스크롤 중 행마다 손 모양 커서 영역을 등록함")

    try checkWheelResponse(editor, in: scroll, window: window)
}

@MainActor
private func checkWheelResponse(_ editor: PointerEditor, in scroll: NSScrollView, window: PointerWindow) throws {
    // Match the reported outline without copying its text or attachment.
    let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    try clipboardImageData(.png).write(to: image)
    editor.resolveAsset = { _ in image }
    defer {
        editor.resolveAsset = nil
        try? FileManager.default.removeItem(at: image)
    }
    let picture = 37
    let rows = (0..<45).map { index -> WorkspaceRow in
        if index == picture {
            return WorkspaceRow(depth: 1, content: [.init(type: .image, assetID: "image", name: "첨부.png")])
        }
        var parts = [WorkspacePart(type: .text, text: "검토 항목 \(index)")]
        if index < 42, index.isMultiple(of: 2) {
            parts.insert(.init(type: .style, style: index.isMultiple(of: 4) ? .checked : .unchecked), at: 0)
        }
        return WorkspaceRow(depth: 0, content: parts)
    }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    try editor.loadWorkspace(rows)
    let index = editor.lines[picture].start
    editor.scrollRangeToVisible(NSRange(location: index, length: 1))
    scroll.layoutSubtreeIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    guard let frame = editor.attachmentFrame(at: index), editor.imageAttachment(at: index) != nil else {
        preconditionFailure("휠 검사 이미지가 배치되지 않음")
    }
    let clip = scroll.contentView
    scroll.verticalLineScroll = 20
    let start = frame.minY - 2 * scroll.verticalLineScroll
    editor.scroll(NSPoint(x: 0, y: start))
    scroll.layoutSubtreeIfNeeded()
    window.pointer = editor.convert(NSPoint(x: frame.midX, y: start + scroll.verticalLineScroll), to: nil)
    let selection = editor.selectedRanges

    // A burst may be coalesced. Check its total progress separately from single-notch latency.
    _ = wheelStep(-1, count: 3, editor: editor, scroll: scroll)
    _ = wheelStep(1, count: 3, editor: editor, scroll: scroll)
    precondition(clip.bounds.minY < frame.minY, "휠 검사 시작 위치가 이미지 위쪽을 벗어남")
    var samples: [Double] = []
    for direction: Int32 in [-1, 1] {
        let boundary = direction < 0 ? frame.maxY : frame.minY
        func crossed() -> Bool {
            (boundary - clip.bounds.minY) * CGFloat(direction) >= scroll.verticalLineScroll
        }
        for _ in 0..<32 {
            samples.append(wheelStep(direction, count: 1, editor: editor, scroll: scroll))
            if crossed() { break }
        }
        precondition(crossed(), "휠로 이미지 구간을 통과하지 못함")
    }
    precondition(editor.selectedRanges == selection)
    samples.sort()
    let p95 = samples[Int(ceil(Double(samples.count) * 0.95)) - 1]
    print(String(format: "일반 휠 %d회 · 첫 이동과 커서 갱신 p95 %.2f ms", samples.count, p95))
    precondition(p95 <= 100, "휠 입력 후 첫 이동과 커서 갱신이 100ms를 초과함 (p95 \(p95)ms)")
}

@MainActor
private func wheelStep(_ delta: Int32, count: Int, editor: PointerEditor, scroll: NSScrollView) -> Double {
    let clip = scroll.contentView
    let origin = clip.bounds.minY
    let expected = scroll.verticalLineScroll * CGFloat(count)
    var sent = 0
    let start = CACurrentMediaTime()

    // AppKit can animate a notch. Measure first progress, then wait for the previous motion to settle.
    var first: Double?
    var last = start
    var peak: CGFloat = 0
    while true {
        if sent < count, CACurrentMediaTime() - start >= Double(sent) * 0.025 {
            // Send only to this editor, never to the system event queue.
            let raw = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                              wheel1: delta, wheel2: 0, wheel3: 0)!
            raw.flags = []
            let event = NSEvent(cgEvent: raw)!
            precondition(event.type == .scrollWheel && !event.hasPreciseScrollingDeltas &&
                         event.phase.isEmpty && event.momentumPhase.isEmpty && event.scrollingDeltaY == CGFloat(delta))
            editor.scrollWheel(with: event)
            sent += 1
        }
        let now = CACurrentMediaTime()
        let progress = (origin - clip.bounds.minY) * CGFloat(delta)
        precondition(now - start < 0.5, "휠 \(count)칸 이동 지연 · \(progress)pt / \(expected)pt")
        precondition(progress >= peak - 1 && progress <= expected * 2, "휠 역행 또는 도약 · \(progress)pt")
        if progress > peak {
            peak = progress
            last = now
        }
        if first == nil, progress >= 1 {
            let before = editor.handRects
            editor.resetCursorRects()
            // TextKit may register the single attachment's own cursor.
            precondition(editor.handRects - before <= 1, "휠 이동 중 행별 커서 영역을 다시 등록함")
            first = CACurrentMediaTime()
        }
        if sent == count, let first, progress >= expected / 2, now - last >= 0.05 {
            return (first - start) * 1_000
        }
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.004))
    }
}
