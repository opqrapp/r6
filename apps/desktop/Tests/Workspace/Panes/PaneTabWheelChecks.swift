import AppKit

@MainActor
func checkPaneTabWheel() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let docs = try (1...6).map { index in
        let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "결정 사항")])
        return try store.create(.document, name: "회의 \(index)", parent: nil, rows: [row])
    }
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    window.setContentSize(CGSize(width: 630, height: 500))
    window.contentView?.layoutSubtreeIfNeeded()
    let bar = owner.paneView.tabBar

    func wheel(_ y: Int32 = 0, x: Int32 = 0, over view: NSView,
               units: CGScrollEventUnit = .line, shift: Bool = false) {
        precondition(view.window === window && !view.isHiddenOrHasHiddenAncestor)
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let point = window.convertPoint(toScreen: view.convert(center, to: nil))
        // Send directly to the hit view. CGEvent uses the top left of the primary screen.
        let raw = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                          wheel1: y, wheel2: x, wheel3: 0)!
        raw.flags = shift ? .maskShift : []
        raw.location = CGPoint(x: point.x, y: NSScreen.screens[0].frame.maxY - point.y)
        let event = NSEvent(cgEvent: raw)!
        precondition(event.hasPreciseScrollingDeltas == (units == .pixel))
        precondition(event.modifierFlags.contains(.shift) == shift)
        precondition((event.scrollingDeltaX != 0) == (x != 0) && (event.scrollingDeltaY != 0) == (y != 0))
        view.scrollWheel(with: event)
    }

    var showing: Bool { bar.subviews.contains { $0 is PaneTabScrollIndicator && !$0.isHidden } }
    precondition(bar.tabs.count == 1)
    wheel(-1, over: bar.tabs.values.first!)
    precondition(!showing)

    for doc in docs { try owner.openPaneTab(doc.id) }
    let ids = owner.paneLayout.tabIDs
    precondition(ids.count == docs.count)
    owner.activateTab(ids[0])
    window.contentView?.layoutSubtreeIfNeeded()
    let headers = ids.map { bar.tabs[$0]! }
    var visible: [UUID] { headers.filter { !$0.isHidden }.map(\.id) }
    let layout = owner.paneLayout
    let editor = owner.editor!
    let selection = NSRange(location: 0, length: 2)
    editor.setSelectedRange(selection)
    let count = visible.count
    precondition((1..<ids.count).contains(count) && window.firstResponder === editor)
    let first = Array(ids.prefix(count))
    let next = Array(ids.dropFirst().prefix(count))
    precondition(visible == first && !showing)

    wheel(1, over: headers[0])
    wheel(-1, over: bar.addDocument)
    wheel(-24, over: headers[0], units: .pixel)
    wheel(x: -1, over: headers[0])
    wheel(x: -24, over: headers[0], units: .pixel, shift: true)
    precondition(visible == first && !showing)

    wheel(-3, over: headers[0])
    precondition(visible == next && showing)
    bar.positionTabs()
    precondition(visible == next)
    // Include one extra wheel event beyond the last tab.
    for _ in ids.dropFirst(count) { wheel(-1, over: headers.first { !$0.isHidden }!) }
    precondition(visible == Array(ids.suffix(count)))
    precondition(owner.paneLayout == layout && window.firstResponder === editor && editor.selectedRange() == selection)

    let selected = owner.paneView.tabMenu().items.first { $0.state == .on }!
    owner.paneView.runMenuAction(selected)
    precondition(visible == first && !showing && owner.paneLayout == layout)

    wheel(x: -3, over: headers[0], shift: true)
    precondition(visible == next && showing)
    wheel(x: 1, over: headers[1], shift: true)
    precondition(visible == first)

    // Browsing the top strip must not activate it or interrupt typing below it.
    owner.performPaneAction(.split(layout.activePane!, .down))
    window.contentView?.layoutSubtreeIfNeeded()
    let split = owner.paneLayout
    let lower = owner.editor!
    precondition(split.activePane != layout.activePane && window.firstResponder === lower)
    wheel(-1, over: headers[0])
    precondition(visible.first == ids[1] && showing)
    precondition(owner.paneLayout == split && window.firstResponder === lower)
}
