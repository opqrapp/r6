import AppKit

@MainActor
func checkPaneTabDragging() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let doc = try store.create(.document, name: "창 사이의 탭", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(CGSize(width: 790, height: 360))
    let screen = window.screen!.visibleFrame
    window.setFrameTopLeftPoint(CGPoint(x: screen.minX, y: screen.maxY))
    window.alphaValue = 0
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let first = owner.paneLayout.activeTab!.id
    try owner.openPaneTab(doc.id)
    let second = owner.paneLayout.activeTab!.id
    let host = owner.paneView
    let moving = host.tabs[second]!

    func start(_ tab: PaneHeader) {
        let local = CGPoint(x: tab.bounds.midX, y: tab.bounds.midY)
        let point = tab.window!.convertPoint(toScreen: tab.convert(local, to: nil))
        tab.mouseDown(with: mouse(.leftMouseDown, tab, at: point))
    }
    func mouse(_ type: NSEvent.EventType, _ tab: PaneHeader, at point: CGPoint) -> NSEvent {
        let source = tab.window!
        return NSEvent.mouseEvent(with: type, location: source.convertPoint(fromScreen: point), modifierFlags: [],
                                  timestamp: 0, windowNumber: source.windowNumber, context: nil, eventNumber: 0,
                                  clickCount: 1, pressure: 1)!
    }
    func leftEdge(_ header: PaneHeader) -> CGPoint {
        header.window!.convertPoint(toScreen: header.convert(CGPoint(x: 4, y: 16), to: nil))
    }

    let before = leftEdge(host.tabs[first]!)
    start(moving)
    moving.mouseDragged(with: mouse(.leftMouseDragged, moving, at: before))
    precondition(!host.preview.isHidden)
    moving.mouseUp(with: mouse(.leftMouseUp, moving, at: before))
    precondition(owner.paneLayout.tabs.map(\.id) == [second, first] && host.preview.isHidden)

    let outside = CGPoint(x: window.frame.midX, y: window.frame.minY - 15)
    start(moving)
    moving.mouseDragged(with: mouse(.leftMouseDragged, moving, at: outside))
    precondition(owner.paneLayout.tabs.count == 2)
    moving.mouseUp(with: mouse(.leftMouseUp, moving, at: outside))
    guard let detached = owner.detachedWindows.first, detached.paneLayout.activeTab?.id == second else {
        throw WorkspaceIssue("탭을 창 밖에서 놓았는데 분리된 창이 없습니다.")
    }
    let other = detached.window!
    defer { if other.isVisible { other.close() } }
    other.alphaValue = 0
    other.setFrameTopLeftPoint(CGPoint(x: screen.minX, y: screen.maxY - 155))
    other.contentView?.layoutSubtreeIfNeeded()
    let tab = detached.paneView.tabs[second]!
    let target = leftEdge(host.tabs[first]!)
    precondition(!other.frame.contains(target) && owner.paneLayout.tabs.count == 1)

    start(tab)
    tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: target))
    precondition(!host.preview.isHidden && host.preview.drop?.frames.first?.minX == 0)
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: other.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    NSApp.sendEvent(escape)
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
    precondition(host.preview.isHidden && owner.paneLayout.tabs.count == 1 && other.isVisible)

    // A different workspace covering the original tab bar must block drops through to it.
    let foreign = try WorkspaceStore(url: directory.appending(component: "다른 공간"), create: true)
    defer { clearNavigationHistory(foreign) }
    _ = try foreign.create(.document, name: "다른 문서", parent: nil)
    let unrelated = WorkspaceWindow(store: foreign)
    try unrelated.start()
    let cover = unrelated.window!
    defer { cover.close() }
    cover.alphaValue = 0
    cover.setFrame(window.frame, display: false)
    cover.orderFront(nil)
    cover.contentView?.layoutSubtreeIfNeeded()
    start(tab)
    tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: target))
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
    precondition(owner.paneLayout.tabs.count == 1 && unrelated.paneLayout.tabs.count == 1 && other.isVisible)
    cover.orderOut(nil)

    start(tab)
    tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: target))
    precondition(!host.preview.isHidden)
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
    precondition(host.preview.isHidden && owner.paneLayout.tabs.map(\.id) == [second, first])
    precondition(owner.paneLayout.activeTab?.id == second && !other.isVisible)
    print("탭 드래그 순서 변경·창 분리·겹친 창·Esc 취소·원래 탭 줄에 합치기 통과")
}
