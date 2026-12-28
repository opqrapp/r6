import AppKit

@MainActor
func checkSeededSplitEditing(seed: UInt64) throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    var random = EditRandom(state: seed)
    let input = random.pick(["한", "👩🏽‍💻", "한"])
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가X나")])
    let note = try store.create(.document, name: "원본", parent: nil, rows: [row])
    let other = try store.create(.document, name: "미리 보기", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    window.setContentSize(CGSize(width: 1_200, height: 800))
    window.contentView?.layoutSubtreeIfNeeded()
    try owner.openSidebarDocument(note.id, keepOpen: false)
    let original = owner.paneLayout.activeTab!.id
    let left = owner.editor!
    let initial = [0, 2].map { NSValue(range: NSRange(location: $0, length: 1)) }
    left.setSelectedRanges(initial, affinity: .downstream, stillSelecting: false)
    owner.performPaneAction(.split(owner.paneLayout.activePane!, .right))
    let copy = owner.paneLayout.activeTab!.id
    let right = owner.editor!
    guard right !== left, left.selectedRanges == initial,
          owner.paneLayout.groups.allSatisfy({ $0.previewTabID == nil }) else {
        throw WorkspaceIssue("시드 \(seed) 임시 탭 분할 후 원래 선택이나 탭 상태가 바뀌었습니다.")
    }

    let here = NSRange(location: NSNotFound, length: 0)
    let suffix = NSRange(location: ("가X" + input).utf16.count, length: 1)
    let shifted = [initial[0], NSValue(range: suffix)]
    right.setSelectedRange(NSRange(location: 2, length: 0))
    right.insertText(input, replacementRange: here)
    let edited = "가X\(input)나"
    guard left.string == edited, left.selectedRanges == shifted else {
        throw WorkspaceIssue("시드 \(seed) 두 선택 사이 \(input) 입력 후 기대 \(shifted), 실제 \(left.selectedRanges)")
    }

    // Undo from the original while the editor that made the change is behind a preview.
    try owner.openSidebarDocument(other.id, keepOpen: false)
    let preview = owner.paneLayout.activeTab!.id
    owner.activateTab(original)
    left.undo(nil)
    guard left.string == "가X나", right.string == left.string, left.selectedRanges == initial else {
        throw WorkspaceIssue("시드 \(seed) 다른 패널의 입력 실행 취소 후 선택을 복원하지 못했습니다.")
    }
    left.redo(nil)
    guard left.string == edited, right.string == edited, left.selectedRanges == shifted,
          window.firstResponder === left, owner.paneLayout.group(for: preview)?.previewTabID == preview else {
        throw WorkspaceIssue("시드 \(seed) 다시 실행 후 선택·포커스 또는 임시 탭이 바뀌었습니다.")
    }

    owner.activateTab(copy)
    right.setSelectedRange(suffix)
    right.insertText("수정", replacementRange: here)
    guard left.string == "가X\(input)수정", left.selectedRanges.count == 1, left.selectedRange().length == 0 else {
        throw WorkspaceIssue("시드 \(seed) 선택한 글자를 다른 패널에서 교체한 뒤 선택이 남았습니다.")
    }
    // The second range can belong to another row with its own replacement offset.
    right.setSelectedRange(NSRange(location: right.string.utf16.count, length: 0))
    right.insertNewline(nil)
    right.insertText("뒤행", replacementRange: here)
    let last = NSRange(location: left.lines[1].start, length: 1)
    let separateRows = [initial[0], NSValue(range: last)]
    left.setSelectedRanges(separateRows, affinity: .downstream, stillSelecting: false)
    right.setSelectedRange(NSRange(location: last.location, length: 0))
    right.insertText(input, replacementRange: here)
    let moved = (left.string as NSString).range(of: "뒤")
    guard left.selectedRanges == [initial[0], NSValue(range: moved)] else {
        throw WorkspaceIssue("시드 \(seed) 둘째 행에 입력하자 첫째 또는 둘째 행의 선택이 바뀌었습니다.")
    }
    print("시드", seed, "분할 편집과 임시 탭 전환, 실행 취소·다시 실행 후 다중 선택 통과")
    try checkSplitTransfers(owner, tabs: [original, copy], preview: preview, seed: seed)
}

// Keep one view in each window, then undo after the view that recorded the edit closes.
@MainActor
private func checkSplitTransfers(_ owner: WorkspaceWindow, tabs: [UUID], preview: UUID, seed: UInt64) throws {
    try owner.saveCurrent()
    guard let child = owner.detachTab(preview, at: CGPoint(x: 420, y: 470)) else {
        throw WorkspaceIssue("시드 \(seed) 미리 보기 창 분리 실패")
    }
    defer { child.close() }
    var random = EditRandom(state: seed)
    for step in 1...8 {
        let tab = random.pick(tabs)
        let direction = random.pick(PaneDirection.allCases)
        let input = random.pick(["값", "한", "👩🏽‍💻", "🎨"])
        let context = "시드 \(seed) 분할 탭 이동 \(step)단계 \(direction)"
        owner.activateTab(tab)
        let editor = owner.editor!
        let before = editor.string
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertText(input, replacementRange: NSRange(location: NSNotFound, length: 0))
        let caret = editor.selectedRange()
        guard owner.transferTab(tab, to: child, at: 0, in: child.paneLayout.activePane, direction: direction),
              child.editor === editor, child.editor?.selectedRange() == caret, child.current === owner.current,
              child.window?.isDocumentEdited == true, owner.window?.isDocumentEdited == true else {
            throw WorkspaceIssue(context + " 이동 후 편집기·커서·저장 상태 불일치")
        }

        child.performPaneAction(.closeTab(tab))
        guard child.paneLayout.tabIDs == [preview], child.window?.isDocumentEdited == false,
              let remaining = owner.editor, remaining.string == input + before else {
            throw WorkspaceIssue(context + " 이동한 탭을 닫자 다른 탭의 상태 변경")
        }
        remaining.undo(nil)
        guard remaining.string == before else { throw WorkspaceIssue(context + " 실행 취소 실패") }
        remaining.redo(nil)
        try child.reopenPanes()
        guard child.paneLayout.activeTab?.id == tab, child.current === owner.current,
              child.editor?.string == input + before, child.editor?.selectedRange() == caret,
              child.window?.isDocumentEdited == true else {
            throw WorkspaceIssue(context + " 다시 실행 후 닫은 탭 복원 실패")
        }
        try child.saveCurrent()
        guard child.transferTab(tab, to: owner, at: 0, in: owner.paneLayout.activePane, direction: direction),
              owner.paneLayout.groups.count == 2, Set(owner.paneLayout.tabIDs) == Set(tabs),
              owner.window?.isDocumentEdited == false, child.window?.isDocumentEdited == false else {
            throw WorkspaceIssue(context + " 저장 후 원래 창으로 이동 실패")
        }
    }
    print("시드", seed, "같은 문서 분할 탭의 창 이동·닫기·실행 취소·재열기 8회 통과")
}
