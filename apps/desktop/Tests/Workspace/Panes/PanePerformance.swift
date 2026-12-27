import AppKit

// Neither mode measures the display server's next frame. With --draw include
// synchronous AppKit drawing and submission of the Core Animation transaction.
@MainActor
func checkPanePerformance() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    func create(_ name: String) throws -> WorkspaceEntry {
        let body = String(repeating: "다음 회의 준비", count: 5)
        let rows = (0..<10_000).map { index in
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(name) \(index) \(body)")])
        }
        return try store.create(.document, name: name, parent: nil, rows: rows)
    }

    let first = try create("회의록")
    let second = try create("후속 작업")
    let extra = try create("일정")
    let owner = WorkspaceWindow(store: store)
    guard let window = owner.window, let root = window.contentView else { preconditionFailure("창 준비 실패") }
    defer { window.close() }
    let draw = CommandLine.arguments.contains("--draw")
    if draw {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        precondition(window.isVisible)
    }
    window.setContentSize(NSSize(width: 1_100, height: 730))
    try owner.start()
    try owner.openDocument(first.id)
    root.layoutSubtreeIfNeeded()
    guard let a = owner.paneLayout.activePane, let left = owner.editor else { preconditionFailure("첫 문서 열기 실패") }
    try owner.openInPane(second.id, at: a, direction: .right)
    root.layoutSubtreeIfNeeded()
    guard let b = owner.paneLayout.activePane, b != a, let right = owner.editor else {
        preconditionFailure("두 번째 문서 분할 실패")
    }

    func checkVisible(_ id: UUID, _ editor: OutlineEditor) {
        guard let tab = owner.paneLayout.group(id)?.active, let content = owner.panes.contents[tab] else { preconditionFailure("열린 패널이 사라졌습니다.") }
        precondition(content.editor === editor && content.scroll.documentView === editor)
        precondition(editor.window === window && !editor.isHiddenOrHasHiddenAncestor && !editor.visibleRect.isEmpty)
    }
    checkVisible(a, left)
    checkVisible(b, right)

    var samples = [String: [Double]]()
    func run(_ action: PaneAction, _ label: String, measured: Bool) {
        let start = CACurrentMediaTime()
        owner.performPaneAction(action)
        root.layoutSubtreeIfNeeded()
        if draw {
            window.displayIfNeeded()
            CATransaction.flush()
        }
        let elapsed = (CACurrentMediaTime() - start) * 1000
        if measured { samples[label, default: []].append(elapsed) }
        if !draw { CATransaction.flush() }
    }

    for i in 0..<304 {
        autoreleasepool {
            let toLeft = i.isMultiple(of: 2)
            run(.activate(toLeft ? a : b), "포커스 전환", measured: i >= 4)
            precondition(owner.editor === (toLeft ? left : right))
            checkVisible(a, left)
            checkVisible(b, right)
        }
    }
    for i in 0..<304 {
        autoreleasepool {
            let frame = owner.paneView.tiles[a]?.frame
            run(.move(b, a, nil), "중앙 교환", measured: i >= 4)
            precondition(owner.paneView.tiles[b]?.frame == frame)
            checkVisible(a, left)
            checkVisible(b, right)
        }
    }
    for i in 0..<304 {
        autoreleasepool {
            let zoomed = i.isMultiple(of: 2)
            run(.zoom(b), "확대와 복귀", measured: i >= 4)
            precondition(owner.paneLayout.zoomed == (zoomed ? b : nil))
            checkVisible(b, right)
            if !zoomed { checkVisible(a, left) }
        }
    }

    for i in 0..<34 {
        autoreleasepool {
            run(.document(extra.id, b, .down), "다른 문서 분할", measured: i >= 4)
            guard let c = owner.paneLayout.activePane, let third = owner.editor else { preconditionFailure() }
            precondition(c != a && c != b && third !== right && owner.panes.sessions.count == 3)
            checkVisible(c, third)
            run(.move(c, a, .up), "다른 패널 위로 이동", measured: i >= 4)
            checkVisible(a, left)
            checkVisible(b, right)
            checkVisible(c, third)
            precondition(owner.paneView.tiles[c]!.frame.maxY <= owner.paneView.tiles[a]!.frame.minY)
            run(.close(c), "닫고 합치기", measured: i >= 4)
            precondition(owner.panes.contents.count == 2 && owner.panes.session(for: extra.id) == nil)
            checkVisible(a, left)
            checkVisible(b, right)
        }
    }
    precondition(!window.isDocumentEdited && owner.panes.sessions.allSatisfy { !$0.dirty })
    let entries = try store.entries()
    precondition(entries.contains(first) && entries.contains(second))
    let timing = draw ? "AppKit 그리기와 Core Animation 제출까지" : "AppKit 레이아웃까지"
    for label in samples.keys.sorted() {
        let sorted = samples[label]!.sorted()
        let percentile = Int(ceil(Double(sorted.count) * 0.95)) - 1
        let p95 = String(format: "%.2f", sorted[percentile])
        print("1만 행 문서 3개 · \(label) \(sorted.count)회 p95 \(p95) ms (\(timing))")
    }
}
