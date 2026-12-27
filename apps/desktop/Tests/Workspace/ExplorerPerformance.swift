import AppKit

/// Measure one input through layout and optional drawing submission, excluding display server latency.
@MainActor
func checkExplorerPerformance() {
    let suite = "r6.explorer.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let panes = ExplorerPanes(name: "개인", defaults: defaults)
    let window = NSWindow(contentRect: panes.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = panes
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let draw = CommandLine.arguments.contains("--draw")
    if draw {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        precondition(window.isVisible)
    }

    let root = WorkspaceEntry(id: "root", parent: nil, name: "모음", kind: .folder)
    let folders = (0..<2_000).map { index in
        WorkspaceEntry(id: String(index), parent: root.id, name: "자료 \(index)", kind: .folder)
    }
    let docs = (0..<8).map { index in
        WorkspaceEntry(id: "doc\(index)", parent: "0", name: "문서 \(index)", kind: .document)
    }
    let sidebar = panes.tree
    let tree = sidebar.tree
    sidebar.reload([root] + folders + docs, currentID: docs[0].id, selectID: docs[0].id)
    let pins = docs.map { SidebarDestination(target: .document($0.id), documentID: $0.id, title: $0.name, path: "") }
    panes.update(pins, current: .document(docs[0].id))
    panes.layoutSubtreeIfNeeded()
    window.makeFirstResponder(tree)
    precondition(tree.numberOfRows == 2_009 && tree.selectedRow == 2)
    var requests = 0
    sidebar.onExpand = { _ in requests += 1 }
    sidebar.onCollapse = { _ in requests += 1 }
    sidebar.onAction = { _, _ in requests += 1 }

    func measure(_ label: String, action: (Int) -> Void) {
        var timings: [Double] = []
        for index in 0..<108 {
            autoreleasepool {
                let start = CACurrentMediaTime()
                action(index)
                panes.layoutSubtreeIfNeeded()
                if draw {
                    window.displayIfNeeded()
                    CATransaction.flush()
                }
                let elapsed = (CACurrentMediaTime() - start) * 1_000
                if index >= 8 { timings.append(elapsed) }
                if !draw { CATransaction.flush() }
            }
        }
        timings.sort()
        print(label, String(format: "p50 %.2f ms, p95 %.2f ms", timings[49], timings[94]))
    }

    print("탐색기 2,000개 폴더, 동작별 100회", draw ? "그리기 제출 포함" : "배치까지")
    func arrow(_ code: UInt16, _ text: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: text,
                         charactersIgnoringModifiers: text, isARepeat: true, keyCode: code)!
    }
    let down = arrow(125, "\u{F701}")
    let up = arrow(126, "\u{F700}")
    measure("방향키 이동") { tree.keyDown(with: $0.isMultiple(of: 2) ? down : up) }
    precondition(tree.selectedRow == 2)
    measure("문서 8개 접기·펼치기") { index in
        sidebar.activate(row: 1, openFile: false)
        precondition(tree.numberOfRows == (index.isMultiple(of: 2) ? 2_001 : 2_009))
    }
    measure("폴더 2,000개 접기·펼치기") { index in
        sidebar.activate(row: 0, openFile: false)
        precondition(tree.numberOfRows == (index.isMultiple(of: 2) ? 1 : 2_009))
    }
    let divider = panes.divider
    let origin = panes.convert(NSPoint(x: 90, y: divider.frame.midY), to: nil)
    func mouse(_ type: NSEvent.EventType, _ offset: Int) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: origin.x, y: origin.y + CGFloat(offset)),
                          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                          eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    divider.mouseDown(with: mouse(.leftMouseDown, 0))
    measure("경계 드래그 1pt") { divider.mouseDragged(with: mouse(.leftMouseDragged, $0 + 1)) }
    divider.mouseUp(with: mouse(.leftMouseUp, 108))
    precondition(panes.list.enclosingScrollView!.frame.height == 196)
    measure("제목 드롭으로 순서 변경") { _ in
        let point = NSPoint(x: 36, y: panes.treeHeader.frame.midY)
        panes.pinHeader.onDrop?(panes.convert(point, to: nil))
    }
    precondition(!panes.pinHeader.isFirst && requests == 0)
}
