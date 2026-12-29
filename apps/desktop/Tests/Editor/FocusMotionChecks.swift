import AppKit

@MainActor
func checkFocusMotion(in window: CaretWindow) throws {
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    let view = OutlineEditor(frame: scroll.bounds)
    view.allowsMotion = editor.allowsMotion
    window.contentView = scroll
    scroll.documentView = view
    window.makeFirstResponder(view)
    defer { view.stopMotion() }

    func surface() -> CALayer? {
        let surfaces = view.layer?.sublayers?.filter { $0.name == "r6.rows" } ?? []
        precondition(surfaces.count <= 1, "집중 전환 표면이 중첩됨")
        return surfaces.first
    }
    func row(_ id: UInt64) -> CALayer {
        guard let sprite = surface()?.sublayers?.first(where: { $0.name == "row.\(id)" }) else {
            preconditionFailure("집중 전환에서 행 \(id) 누락")
        }
        return sprite
    }
    func slide(_ id: UInt64) -> CABasicAnimation {
        guard let move = row(id).animation(forKey: "r6.branch") as? CABasicAnimation else {
            preconditionFailure("집중 전환에서 행 \(id) 이동 누락")
        }
        return move
    }
    func checkBranch(entering: Bool) {
        guard view.motionEnabled else {
            precondition(surface() == nil)
            return
        }
        let title = slide(3)
        guard let offset = title.fromValue as? CGPoint else { preconditionFailure("집중 행의 시작점 누락") }
        precondition(entering ? offset.x > 0 && offset.y > 0 : offset.x < 0 && offset.y < 0)
        precondition(abs(title.duration - 0.330) < 0.001)
        for id: UInt64 in [2, 4, 5] {
            let move = slide(id)
            guard let start = move.fromValue as? CGPoint else { preconditionFailure("행 \(id)의 시작점 누락") }
            precondition(abs(start.x - offset.x) < 1 && abs(start.y - offset.y) < 1, "행 \(id)이 따로 이동함")
            precondition(move.beginTime == title.beginTime && move.duration == title.duration)
        }
        for id: UInt64 in [3, 4] {
            precondition(row(id).animation(forKey: "r6.focusFade") == nil)
        }
        for id: UInt64 in [2, 5] {
            guard let fade = row(id).animation(forKey: "r6.focusFade") as? CABasicAnimation else {
                preconditionFailure("집중 범위 밖 행의 투명도 전환 누락")
            }
            precondition(fade.beginTime == title.beginTime && fade.duration == title.duration)
            precondition((fade.fromValue as? NSNumber)?.floatValue == (entering ? 1 : 0))
            precondition(row(id).opacity == (entering ? 0 : 1))
        }
    }

    let data = Data("""
    {"version":1,"rows":[{"id":1,"parent":0,"text":"이번 주"},{"id":2,"parent":1,"text":"금요일"},
    {"id":3,"parent":1,"text":"주말"},{"id":4,"parent":3,"text":"산책"},{"id":5,"parent":1,"text":"다음 주 준비"}]}
    """.utf8)
    try view.load(data)
    view.focus(on: 0)
    view.stopMotion()
    view.setSelectedRange(NSRange(location: view.lines[2].start, length: 0))
    window.displayIfNeeded()
    view.focusInRow(nil)
    precondition(view.string == "주말\n산책" && view.selectedRange() == NSRange(location: 0, length: 0))
    checkBranch(entering: true)
    view.stopMotion()
    view.focusOutRow(nil)
    precondition(view.focusID == 1 && view.selectedRange().location == view.lines[2].start)
    checkBranch(entering: false)
    view.stopMotion()

    func checkFold(entering: Bool) {
        guard view.motionEnabled else {
            precondition(surface() == nil)
            return
        }
        guard let clip = surface()?.sublayers?.first(where: { $0.name == "r6.focusChildren" }),
              let reveal = clip.animation(forKey: "r6.focusReveal") as? CABasicAnimation,
              let from = reveal.fromValue as? NSNumber, let to = reveal.toValue as? NSNumber else {
            preconditionFailure("집중 전환 중 자식 접기·펼치기 효과 누락")
        }
        precondition(clip.masksToBounds && clip.sublayers?.contains { $0.name == "row.4" } == true)
        precondition(reveal.keyPath == "bounds.size.height" && reveal.duration == slide(3).duration)
        precondition(entering ? from.doubleValue == 0 && to.doubleValue > 0 : from.doubleValue > 0 && to.doubleValue == 0)
    }
    view.collapseRow(nil)
    view.stopMotion()
    view.focusInRow(nil)
    precondition(view.string == "주말\n산책")
    checkFold(entering: true)
    view.stopMotion()
    view.focusOutRow(nil)
    precondition(view.string == "이번 주\n금요일\n주말\n다음 주 준비")
    checkFold(entering: false)
    try view.verifySaved(data)
    view.stopMotion()

    view.expandRow(nil)
    view.stopMotion()
    view.focusInRow(nil)
    view.focus(on: 3)
    precondition(view.focusID == 4 && view.string == "산책")
    if view.motionEnabled { precondition(abs(slide(4).duration - 0.135) < 0.001) }
    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(view.hasMarkedText() && surface() == nil)
    view.unmarkText()

    // Compare origins inside the clip. Document coordinates jump when focus removes the rows above.
    try view.loadWorkspace((0..<36).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "행 \($0)")]) })
    let target = view.outline.rows[24].id
    view.setSelectedRange(NSRange(location: view.lines[24].start, length: 0))
    view.scrollRangeToVisible(view.selectedRange())
    window.displayIfNeeded()
    if let row = view.visibleRows().first(where: { $0.id == target }) {
        view.scroll(NSPoint(x: 0, y: row.top - view.visibleRect.height / 2))
        window.displayIfNeeded()
    }
    guard let before = view.visibleRows().first(where: { $0.id == target }) else {
        preconditionFailure("스크롤한 검사 대상이 보이지 않음")
    }
    let oldViewport = view.visibleRect
    view.focusInRow(nil)
    precondition(view.visibleRect.minY < oldViewport.minY && view.string == "행 24")
    if view.motionEnabled {
        guard let after = view.visibleRows().first, let delta = slide(target).fromValue as? CGPoint else {
            preconditionFailure("스크롤한 행의 집중 전환 누락")
        }
        let start = after.top - view.visibleRect.minY + delta.y
        precondition(abs(start - (before.top - oldViewport.minY)) < 1, "집중 행의 화면상 출발점이 바뀜")
    } else {
        precondition(surface() == nil)
    }
    view.allowsMotion = false
    view.focusOutRow(nil)
    precondition(view.focusID == nil && surface() == nil)
    window.displayIfNeeded()
    guard let restored = view.visibleRows().first(where: { $0.id == target }) else {
        preconditionFailure("줌아웃 후 진입한 행이 보이지 않음")
    }
    let position = restored.top - view.visibleRect.minY
    precondition(abs(position - (before.top - oldViewport.minY)) <= 1, "줌아웃 후 진입 행의 세로 위치가 바뀜")
    print("집중 진입·복귀, 접힌 자식 노출, 연속 전환과 스크롤 위치 검사 통과")
}
