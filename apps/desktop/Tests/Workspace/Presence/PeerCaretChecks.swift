import AppKit

@MainActor
func checkPeerCarets(in owner: WorkspaceWindow) throws {
    let rows = ["회의 안건 확인 👩🏽‍💻", String(repeating: "긴 문단의 자동 줄바꿈 ", count: 12), "다음 행"].map {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)])
    }
    let document = try owner.store.create(.document, name: "공동 편집 위치", parent: nil, rows: rows)
    try owner.openDocument(document.id)
    let editor = owner.editor!
    let ui = owner.detail.presence
    let client = UUID().uuidString
    let user = UUID().uuidString
    func move(to offset: Int) {
        let location = PresenceLocation(clientID: client, documentID: document.id, rowID: rows[0].id,
                                        offset: offset, endRowID: rows[0].id, endOffset: offset,
                                        outline: false, viewport: nil, activity: .editing)
        let peer = PresencePeer(location: location, userID: user, email: "peer@example.invalid", role: "editor")
        editor.needsDisplay = false
        editor.subviews.first { $0 is PeerOverlay }?.needsDisplay = false
        ui.update(peers: [peer], in: owner)
        precondition(editor.needsDisplay && editor.subviews.contains { $0 is PeerOverlay && $0.needsDisplay })
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }
    func pixels(in area: NSRect) -> Data {
        let image = editor.bitmapImageRepForCachingDisplay(in: area)!
        editor.cacheDisplay(in: area, to: image)
        return Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
    }
    move(to: 1)
    let first = editor.presenceCaret(at: 1)!
    let overlay = editor.subviews.compactMap { $0 as? PeerOverlay }.first!
    precondition(!overlay.acceptsFirstResponder && !overlay.canBecomeKeyView && !overlay.isAccessibilityElement())
    precondition(overlay.hitTest(first.origin) == nil && editor.hitTest(first.origin) !== overlay)
    // Sample the empty space above the first row to catch clipping of a moving label.
    let top = NSRect(x: 0, y: 0, width: 240, height: 30)
    let original = pixels(in: top)
    move(to: 5)
    let next = editor.presenceCaret(at: 5)!
    precondition(first.minX < next.minX && pixels(in: top) != original)
    editor.needsDisplay = false
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    let near = editor.peerCaret(next, at: 5, stacked: 0)
    let opposite = editor.peerCaret(next, at: 5, stacked: 1)
    precondition(editor.needsDisplay && near.minX > next.minX && opposite.minX < next.minX)
    let visible = editor.visibleRows()
    let wrapped = visible.first { $0.index == 1 }!
    let start = editor.presenceCaret(at: editor.lines[1].start)!
    precondition(wrapped.presenceLine(at: start).midY == wrapped.first.midY && wrapped.last.midY > start.midY)
    precondition(editor.peerLabel(above: start, width: 80, rows: visible, occupied: []) == nil)

    // A remote caret inside the native selection must remain visible and clear on departure.
    let selectedRange = NSRange(location: 1, length: 6)
    editor.setSelectedRange(selectedRange)
    let covered = NSRect(x: next.minX - 1, y: next.midY - 4, width: 2, height: 8).integral
    let withCaret = pixels(in: covered)
    ui.update(peers: [], in: owner)
    precondition(overlay.superview == nil && editor.selectedRange() == selectedRange)
    precondition(pixels(in: covered) != withCaret)
    move(to: 5)

    let here = NSRange(location: NSNotFound, length: 0)
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    editor.needsDisplay = false
    editor.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(editor.hasMarkedText() && editor.needsDisplay)
    precondition(editor.presencePosition(line: 0, offset: 1) == 1)
    precondition(editor.presencePosition(line: 0, offset: 3) == 3)
    precondition(editor.presencePosition(line: 0, offset: 5) == 6)
    editor.setMarkedText("한글", selectedRange: NSRange(location: 2, length: 0), replacementRange: here)
    precondition(editor.presencePosition(line: 0, offset: 5) == 7)
    precondition(editor.presencePosition(line: 1, offset: 0) == editor.lines[1].start + 2)
    let snapshot = ui.snapshot(for: owner)!
    precondition(snapshot.offset == 3 && snapshot.endOffset == 3 && snapshot.pointerOffset == nil)
    move(to: 6)
    precondition(editor.hasMarkedText() && editor.presencePosition(line: 0, offset: 6) == 8)
    editor.finishComposition()

    editor.setSelectedRange(NSRange(location: 2, length: 4))
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(editor.presencePosition(line: 0, offset: 1) == 1)
    precondition(editor.presencePosition(line: 0, offset: 4) == 2)
    precondition(editor.presencePosition(line: 0, offset: 6) == 3)
    precondition(editor.presencePosition(line: 0, offset: 7) == 4)
    let selected = ui.snapshot(for: owner)!
    precondition(selected.offset == 2 && selected.endOffset == 6 && editor.hasMarkedText())
    editor.finishComposition()
    print("같은 행의 원격 커서 이동·겹침, 한글 조합과 줄바꿈 위치 검사 통과")
}
