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
    let host = owner.paneView
    let bar = host.tabBar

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
    func escape(in window: NSWindow) {
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(key)
    }

    func barPoint(_ x: CGFloat) -> CGPoint {
        window.convertPoint(toScreen: bar.convert(CGPoint(x: x, y: bar.bounds.midY), to: nil))
    }

    // The workspace stays open when its only tab moves. The empty strip must accept it back.
    do {
        let layout = owner.paneLayout
        let editor = owner.editor!
        let only = host.tabs[first]!
        let middle = CGPoint(x: window.frame.midX, y: window.frame.midY)
        start(only)
        only.mouseDragged(with: mouse(.leftMouseDragged, only, at: middle))
        precondition(owner.paneLayout == layout && owner.detachedWindows.isEmpty)
        only.mouseUp(with: mouse(.leftMouseUp, only, at: middle))
        guard let detached = owner.detachedWindows.first, let other = detached.window,
              let tab = detached.paneView.tabs[first] else {
            throw WorkspaceIssue("주 창의 유일한 탭을 분리하지 못했습니다.")
        }
        precondition(detached.paneLayout == layout && detached.editor === editor && other.isVisible)
        precondition(window.isVisible && owner.paneLayout.tabs.isEmpty && owner.editor == nil)
        precondition(host.superview == nil && !owner.detail.body.subviews.isEmpty)
        precondition(bar.window === window && bar.tabs.isEmpty && !bar.dropBounds.isEmpty)
        other.alphaValue = 0
        other.setFrameTopLeftPoint(CGPoint(x: screen.minX, y: screen.maxY - 155))
        other.contentView?.layoutSubtreeIfNeeded()
        let target = barPoint(bar.dropBounds.midX)
        precondition(!other.frame.contains(target))
        start(tab)
        tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: target))
        precondition(!bar.preview.isHidden)
        tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
        precondition(bar.preview.isHidden && !other.isVisible && owner.detachedWindows.isEmpty)
        precondition(owner.paneLayout == layout && owner.editor === editor && editor.window === window)
        precondition(host.superview === owner.detail.body && window.firstResponder === editor)
    }

    try owner.openPaneTab(doc.id)
    let second = owner.paneLayout.activeTab!.id
    let moving = host.tabs[second]!
    let fixed = host.tabs[first]!
    func belowBar(_ depth: CGFloat) -> CGPoint {
        let point = CGPoint(x: fixed.frame.midX, y: bar.bounds.maxY + depth)
        return window.convertPoint(toScreen: bar.convert(point, to: nil))
    }
    let original = owner.paneLayout
    for point in [barPoint(5), barPoint(bar.bounds.maxX - 5), belowBar(4), belowBar(12)] {
        start(fixed)
        fixed.mouseDragged(with: mouse(.leftMouseDragged, fixed, at: point))
        precondition(bar.preview.isHidden && host.preview.isHidden)
        fixed.mouseUp(with: mouse(.leftMouseUp, fixed, at: point))
        precondition(owner.paneLayout == original && owner.detachedWindows.isEmpty)
    }

    // Go through the full-size title bar. Direct calls to mouseDown bypass AppKit's window drag.
    let title = barPoint(fixed.frame.midX)
    let down = mouse(.leftMouseDown, fixed, at: title)
    let root = window.contentView!
    precondition(root.hitTest(root.superview!.convert(down.locationInWindow, from: nil)) === fixed)
    // On macOS the native title bar can start a window drag before delivering mouseDown to the view.
    precondition(!window.isMovable && !fixed.mouseDownCanMoveWindow && fixed.acceptsFirstMouse(for: down))
    let frame = window.frame
    let body = belowBar(13)
    precondition(frame.contains(body))
    func dragIntoBody() throws -> NSWindow {
        let visible = Set(NSApp.windows.filter(\.isVisible))
        window.sendEvent(mouse(.leftMouseDown, fixed, at: title))
        let responder = window.firstResponder
        window.sendEvent(mouse(.leftMouseDragged, fixed, at: body))
        precondition(window.frame == frame && window.firstResponder === responder)
        precondition(owner.paneLayout == original && owner.detachedWindows.isEmpty)
        guard let panel = NSApp.windows.first(where: {
            $0 is NSPanel && $0.isVisible && $0.ignoresMouseEvents && !visible.contains($0)
        }) else { throw WorkspaceIssue("탭을 본문으로 끌었는데 새 창 미리보기가 없습니다.") }
        precondition(!panel.isKeyWindow)
        return panel
    }

    let returned = try dragIntoBody()
    let initial = returned.frame
    window.sendEvent(mouse(.leftMouseDragged, fixed, at: belowBar(80)))
    precondition(returned.frame != initial && window.frame == frame)
    window.sendEvent(mouse(.leftMouseDragged, fixed, at: title))
    precondition(!returned.isVisible && bar.preview.isHidden)
    window.sendEvent(mouse(.leftMouseUp, fixed, at: title))
    precondition(owner.paneLayout == original && owner.detachedWindows.isEmpty)

    let cancelled = try dragIntoBody()
    escape(in: window)
    precondition(!cancelled.isVisible)
    window.sendEvent(mouse(.leftMouseUp, fixed, at: body))
    precondition(owner.paneLayout == original && owner.detachedWindows.isEmpty)

    let released = try dragIntoBody()
    window.sendEvent(mouse(.leftMouseUp, fixed, at: body))
    guard let child = owner.detachedWindows.first, child.paneLayout.activeTab?.id == first else {
        throw WorkspaceIssue("탭을 본문에서 놓았는데 분리된 창이 없습니다.")
    }
    precondition(!released.isVisible && window.frame == frame && owner.paneLayout.activeTab?.id == second)
    precondition(child.transferTab(first, to: owner, at: 0))
    owner.performPaneAction(.selectTab(second))
    precondition(owner.paneLayout == original && owner.detachedWindows.isEmpty)

    let restored = host.tabs[first]!
    let before = leftEdge(restored)
    start(moving)
    let margin = window.convertPoint(toScreen: bar.convert(CGPoint(x: restored.frame.minX + 4, y: 2), to: nil))
    moving.mouseDragged(with: mouse(.leftMouseDragged, moving, at: margin))
    precondition(!bar.preview.isHidden && host.preview.isHidden)
    moving.mouseDragged(with: mouse(.leftMouseDragged, moving, at: before))
    precondition(!bar.preview.isHidden && host.preview.isHidden)
    moving.mouseUp(with: mouse(.leftMouseUp, moving, at: before))
    precondition(owner.paneLayout.tabs.map(\.id) == [second, first] && bar.preview.isHidden)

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
    other.setFrameTopLeftPoint(CGPoint(x: screen.minX, y: screen.maxY))
    other.contentView?.layoutSubtreeIfNeeded()
    let tab = detached.paneView.tabs[second]!
    let prior = other.frame
    let move = CGPoint(x: prior.midX, y: prior.maxY - 155)
    start(tab)
    tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: move))
    precondition(other.frame == prior)
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: move))
    precondition(other.frame != prior && owner.paneWindows.count == 2 && tab.window === other)
    let target = leftEdge(host.tabs[first]!)
    precondition(!other.frame.contains(target) && owner.paneLayout.tabs.count == 1)

    start(tab)
    tab.mouseDragged(with: mouse(.leftMouseDragged, tab, at: target))
    let line = bar.preview.drop!.frames[0]
    precondition(!bar.preview.isHidden && bar.dropBounds.contains(line))
    precondition(abs(line.midX - host.tabs[first]!.frame.minX) <= 2)
    escape(in: other)
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
    precondition(bar.preview.isHidden && owner.paneLayout.tabs.count == 1 && other.isVisible)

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
    precondition(!bar.preview.isHidden)
    tab.mouseUp(with: mouse(.leftMouseUp, tab, at: target))
    precondition(bar.preview.isHidden && owner.paneLayout.tabs.map(\.id) == [second, first])
    precondition(owner.paneLayout.activeTab?.id == second && !other.isVisible)

    // Cross from the editor to the sibling title bar, then back before committing.
    window.setContentSize(CGSize(width: 790, height: 560))
    window.contentView?.layoutSubtreeIfNeeded()
    let top = owner.paneLayout.activePane!
    owner.performPaneAction(.split(top, .down))
    let bottom = owner.paneLayout.activePane!
    let pane = host.tiles[bottom]!.header
    let upper = host.tiles[top]!
    precondition(bottom != top && !pane.isHidden)
    let local = CGPoint(x: upper.bounds.midX, y: upper.bounds.midY)
    let center = window.convertPoint(toScreen: upper.convert(local, to: nil))
    let destination = host.tabs[first]!
    let send = leftEdge(destination)
    let anchor = bar.newTabAnchor
    let grip = CGPoint(x: anchor.midX, y: anchor.midY)
    precondition(bar.dropBounds.contains(anchor) && anchor.minX > destination.frame.maxX)
    precondition(bar.hitTest(bar.convert(grip, to: bar.superview)) === bar)
    let create = window.convertPoint(toScreen: bar.convert(grip, to: nil))
    start(pane)
    pane.mouseDragged(with: mouse(.leftMouseDragged, pane, at: create))
    precondition(host.preview.isHidden && bar.preview.drop?.frames == [anchor])
    pane.mouseDragged(with: mouse(.leftMouseDragged, pane, at: barPoint(5)))
    precondition(host.preview.isHidden && bar.preview.isHidden)
    pane.mouseDragged(with: mouse(.leftMouseDragged, pane, at: send))
    precondition(host.preview.isHidden && bar.preview.drop?.frames == [destination.frame])
    pane.mouseDragged(with: mouse(.leftMouseDragged, pane, at: center))
    precondition(bar.preview.isHidden && host.preview.drop?.frames.count == 2)
    pane.mouseDragged(with: mouse(.leftMouseDragged, pane, at: send))
    pane.mouseUp(with: mouse(.leftMouseUp, pane, at: send))
    precondition(host.preview.isHidden && bar.preview.isHidden)
    precondition(owner.paneLayout.tabs.first?.panes == [top])
    precondition(owner.paneLayout.tabs.last?.panes.contains(bottom) == true)
    print("탭 드래그 순서 변경·본문과 창 밖 분리·미리보기와 취소·마지막 탭 이동·겹친 창 합치기·패널 이동 통과")
}
