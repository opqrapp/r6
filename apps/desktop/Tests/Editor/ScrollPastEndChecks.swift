import AppKit

@MainActor
func checkScrollPastEnd() throws {
    let frame = NSRect(x: 0, y: 0, width: 420, height: 300)
    let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: frame)
    editor.allowsMotion = false
    let scroll = editor.makeScrollView()
    scroll.scrollerStyle = .overlay
    window.contentView = scroll
    window.makeFirstResponder(editor)

    func layout() {
        scroll.layoutSubtreeIfNeeded()
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        window.displayIfNeeded()
    }

    func load(_ texts: [String]) throws {
        try editor.loadWorkspace(texts.map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) })
        layout()
    }

    func scrollToBottom() {
        let text = editor.string
        let selection = editor.selectedRanges
        editor.scroll(NSPoint(x: 0, y: editor.bounds.maxY))
        layout()
        precondition(editor.string == text && editor.selectedRanges == selection)
    }

    @discardableResult
    func checkLastLineAtTop(_ label: String) -> RowLayout {
        scrollToBottom()
        guard let row = editor.visibleRows().last, row.index == editor.lines.indices.last else {
            preconditionFailure("\(label)에서 마지막 행이 보이지 않음")
        }
        let gap = row.last.minY - scroll.contentView.bounds.minY
        precondition(gap >= -1 && gap <= OutlineEditor.workspaceVerticalInset + 1, "\(label) 위 여백 \(gap)")
        return row
    }

    // Do not prime the viewport with visibleRows() or layoutViewport() before the first scroll.
    scroll.hasVerticalScroller = false
    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    editor.insertText("한 줄", replacementRange: here)
    editor.insertNewline(nil)
    scroll.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    checkLastLineAtTop("스크롤바 없는 첫 Return")
    checkTypingAtTop(editor, in: scroll)

    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    editor.insertText(String(repeating: "가", count: 28), replacementRange: here)
    scroll.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let firstWrap = checkLastLineAtTop("스크롤바 없는 첫 입력")
    precondition(firstWrap.first.minY < firstWrap.last.minY)

    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    editor.insertText("첫 줄\n둘째 줄\n셋째 줄", replacementRange: here)
    checkLastLineAtTop("스크롤바 없는 여러 줄 입력")
    scroll.hasVerticalScroller = true

    try load(["한 줄"])
    scrollToBottom()
    precondition(scroll.contentView.bounds.minY == 0)

    try load(["장소 예약", "초대장 보내기"])
    editor.moveToEndOfDocument(nil)
    checkLastLineAtTop("짧은 문서")
    let top = scroll.contentView.bounds.minY
    editor.insertNewline(nil)
    layout()
    precondition(editor.string == "장소 예약\n초대장 보내기\n")
    precondition(editor.selectedRange() == NSRange(location: editor.string.utf16.count, length: 0))
    precondition(abs(scroll.contentView.bounds.minY - top) <= 1, "Return 직후 화면이 이동함")
    checkLastLineAtTop("마지막 빈 행")
    window.setContentSize(NSSize(width: frame.width, height: 480))
    layout()
    checkLastLineAtTop("창 높이 변경")

    try load([String(repeating: "자동 줄바꿈 ", count: 12)])
    let wrapped = checkLastLineAtTop("자동 줄바꿈")
    precondition(wrapped.first.minY < wrapped.last.minY)
    precondition(abs(wrapped.last.minY - scroll.contentView.bounds.minY) <= 1, "앞줄이 위에 걸림")

    editor.textContainerInset.height = OutlineEditor.workspaceVerticalInset
    try editor.loadWorkspace([
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "일정")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "준비")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "초대장")])
    ])
    editor.fold(true, at: 1)
    layout()
    precondition(checkLastLineAtTop("접힌 마지막 가지").collapsed)

    try load((1...200).map { "회의 안건 \($0)" })
    editor.setSelectedRange(NSRange(location: 0, length: 2))
    // The first jump can replace estimated paragraph heights with measured ones.
    scrollToBottom()
    checkLastLineAtTop("긴 문서")
    checkUserScrolling(editor, in: scroll)

    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    layout()
    scrollToBottom()
    precondition(scroll.contentView.bounds.minY == 0 && editor.frame.height == scroll.contentView.bounds.height)
}

@MainActor
private func checkUserScrolling(_ editor: OutlineEditor, in scroll: NSScrollView) {
    if NSTextView.isCompatibleWithResponsiveScrolling {
        precondition(OutlineEditor.isCompatibleWithResponsiveScrolling)
    }
    let center = NotificationCenter.default
    let start = NSScrollView.willStartLiveScrollNotification
    let moved = NSScrollView.didLiveScrollNotification
    let selection = editor.selectedRanges
    editor.keepCaretOnLiveResize = true
    editor.scroll(NSPoint(x: 0, y: 30))
    center.post(name: moved, object: NSScrollView())
    precondition(editor.keepCaretOnLiveResize, "프로그램 이동이나 다른 패널의 스크롤에 반응함")

    // A wheel with no gesture phases still interrupts caret following.
    center.post(name: moved, object: scroll)
    precondition(!editor.keepCaretOnLiveResize, "휠 이동 후에도 커서를 따라감")
    editor.keepCaretOnLiveResize = true
    center.post(name: start, object: scroll)
    precondition(!editor.keepCaretOnLiveResize && editor.selectedRanges == selection)
}

@MainActor
private func checkTypingAtTop(_ editor: OutlineEditor, in scroll: NSScrollView) {
    let clip = scroll.contentView
    let top = clip.bounds.minY
    let height = editor.frame.height
    precondition(top > 0 && !scroll.hasVerticalScroller)

    // A transient jump can be undone before insertText returns.
    let center = NotificationCenter.default
    let posted = clip.postsBoundsChangedNotifications
    clip.postsBoundsChangedNotifications = true
    let observer = center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in
        MainActor.assumeIsolated {
            precondition(abs(clip.bounds.minY - top) <= 1, "글자를 입력하는 동안 화면이 이동함")
        }
    }
    defer {
        center.removeObserver(observer)
        clip.postsBoundsChangedNotifications = posted
    }
    for character in "두 번째 줄" {
        editor.insertText(String(character), replacementRange: here)
        scroll.layoutSubtreeIfNeeded()
        editor.window?.displayIfNeeded()
        precondition(abs(clip.bounds.minY - top) <= 1 && abs(editor.frame.height - height) <= 1)
    }
    precondition(editor.string == "한 줄\n두 번째 줄")
}
