import AppKit

@MainActor
func checkCompletedTasks(in view: OutlineEditor) throws {
    let tasks: [(Int, RowStyle, String)] = [
        (0, .unchecked, "자료 전달"), (1, .unchecked, "첨부 확인"),
        (1, .checked, "이미 완료"), (0, .unchecked, "메일 쓰기")
    ]
    let rows = tasks.map { depth, style, text in
        WorkspaceRow(depth: depth, content: [.init(type: .style, style: style), .init(type: .text, text: text)])
    }
    try view.loadWorkspace(rows)
    let parent = view.outline.rows[0].id, child = view.outline.rows[1].id, next = view.outline.rows[3].id
    view.setHidesCompletedRows(true)
    view.restore(.init(child, 1))
    view.toggleTask(at: 0)
    precondition(view.isPendingCompletion(parent) && view.outline.rows[0].style == .checked)
    precondition(view.textStorage?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil)
    precondition(view.lines.map(\.row) == [0, 1, 3] && view.lines[1].controls.inheritedCompletion)
    precondition(view.outline.rows[1].style == .unchecked && view.selection().first == child)
    precondition(view.completedBranch(containing: 2) == 0 && view.hiddenCompletedBranch(containing: 2) == 2)
    precondition(view.hiddenCompletedBranch(containing: 1) == nil && !view.containsHiddenCompletedRows(in: 0...1))
    precondition(view.excludingHiddenCompletedRows(from: 0...3) == [0...1, 3...3])

    // A new pane must not copy a temporary projection without its expiry.
    let split = OutlineEditor(frame: view.frame)
    split.openPane(from: view)
    precondition(split.string == "메일 쓰기" && !split.isPendingCompletion(parent))
    view.undo(nil)
    precondition(!view.isPendingCompletion(parent) && view.outline.rows[0].style == .unchecked)
    precondition(view.selection().first == child && view.selection().start == 1)

    view.toggleTask(at: 0)
    view.setHidesCompletedRows(false)
    precondition(!view.isPendingCompletion(parent) && view.lines.count == rows.count)
    view.setHidesCompletedRows(true)
    precondition(view.string == "메일 쓰기")
    view.setHidesCompletedRows(false)
    view.toggleTask(at: 0)
    view.setHidesCompletedRows(true)

    // Exercise selection changes, a hidden child and an empty scope during the same run-loop wait.
    let selected = OutlineEditor(frame: view.frame)
    try selected.loadWorkspace([rows[0], rows[3]])
    selected.setHidesCompletedRows(true)
    selected.toggleTask(at: 0)
    selected.restore(.init(selected.outline.rows[1].id, 0, end: 2))
    let branch = OutlineEditor(frame: view.frame)
    try branch.loadWorkspace([rows[0], rows[1], rows[3]])
    branch.setHidesCompletedRows(true)
    branch.toggleTask(at: 1)
    precondition(branch.lines.count == 3 && branch.lines[0].controls.hiddenCompletedChildCount == 0)
    let last = OutlineEditor(frame: view.frame)
    try last.loadWorkspace([rows[0]])
    last.setHidesCompletedRows(true)
    last.toggleTask(at: 0)
    precondition(!last.completionScopeIsEmpty)

    view.restore(.init(child, 1))
    view.window?.displayIfNeeded()
    let start = ContinuousClock.now
    view.toggleTask(at: 0)
    view.toggleTask(at: 3)
    precondition(view.isPendingCompletion(parent) && view.isPendingCompletion(next))
    view.toggleTask(at: 3)
    precondition(view.isPendingCompletion(parent) && !view.isPendingCompletion(next))
    let saved = try view.workspaceRows()
    let deadline = start + .seconds(2)
    while view.visibleIndex(ofID: parent) != nil, ContinuousClock.now < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    precondition(ContinuousClock.now >= start + .milliseconds(625), "체크한 항목이 너무 일찍 사라짐")
    precondition(!view.isPendingCompletion(parent) && view.string == "메일 쓰기")
    precondition(view.selection().first == next && view.selection().start == 0)
    precondition(view.excludingHiddenCompletedRows(from: 0...3) == [3...3])
    let hidden = try view.workspaceRows()
    precondition(saved == hidden && hidden[3] == rows[3])
    checkCompletionLayers(in: view, parent: parent, child: child, next: next)

    while (!last.completionScopeIsEmpty || selected.lines.count != 1 || branch.lines.count != 2),
          ContinuousClock.now < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    precondition(last.completionScopeIsEmpty && !last.canEditVisibleRows)
    precondition(branch.lines.map(\.row) == [0, 2] && branch.lines[0].controls.hiddenCompletedChildCount == 1)
    precondition(selected.string == "메일 쓰기" && selected.selectedRange() == NSRange(location: 0, length: 2))
    view.stopMotion()
    print("완료 항목 표시 유지, 재클릭·실행 취소, 선택과 숨김 보호 통과")
}

@MainActor
private func checkCompletionLayers(in view: OutlineEditor, parent: UInt64, child: UInt64, next: UInt64) {
    let surface = view.layer?.sublayers?.first { $0.name == "r6.rows" }
    if !view.motionEnabled { precondition(surface == nil) }
    // The render server may already have completed the animation by the next run-loop turn.
    guard let surface else { return }
    let fading = surface.sublayers?.first { $0.name == "r6.completed" }
    let names = fading?.sublayers?.compactMap(\.name) ?? []
    precondition(names.contains("row.\(parent)") && names.contains("row.\(child)"))
    precondition(fading?.opacity == 0 && fading?.animation(forKey: "r6.branch") == nil)
    let below = surface.sublayers?.first { $0.name == "row.\(next)" }
    if let slide = below?.animation(forKey: "r6.branch") as? CABasicAnimation {
        precondition((slide.fromValue as? CGPoint)?.y ?? 0 > 0)
        if let fade = fading?.animation(forKey: "opacity") {
            let duration = slide.beginTime - fade.beginTime + slide.duration
            precondition(fade.duration > 0 && abs(duration - 0.190) < 0.001)
        }
    }
}
