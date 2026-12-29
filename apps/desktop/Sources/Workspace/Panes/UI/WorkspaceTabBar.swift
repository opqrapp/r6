import AppKit

/// A strip only routes gestures to its own pane, even when another pane has focus.
final class WorkspaceTabBar: NSView {
    private static let inset: CGFloat = 4
    private static let buttonSize: CGFloat = 26
    private static let gripWidth = buttonSize - inset
    private static let minimumTabWidth: CGFloat = 85
    private static let toolsWidth = 3 * buttonSize
    var minimumTitlebarWidth: CGFloat {
        let titles = tabs.count > 1 ? 2 * Self.minimumTabWidth : Self.minimumTabWidth
        return titles + 3 * Self.inset + Self.toolsWidth + Self.gripWidth
    }

    weak var owner: WorkspaceWindow?
    let pane: UUID?
    private(set) var tabs: [UUID: PaneHeader] = [:]
    let preview = PanePreview()
    var dropBounds: CGRect { bounds }
    private(set) var newTabAnchor = CGRect(x: 4, y: 6, width: 26, height: 26)
    private var trailingSpace = CGRect.zero
    private var firstSpaceClick: TimeInterval?
    private var viewport = PaneTabViewport()
    private let scrollIndicator = PaneTabScrollIndicator(frame: .zero)

    private lazy var splitRight = splitButton("rectangle.split.2x1", .right)
    private lazy var splitDown = splitButton("rectangle.split.1x2", .down)
    private(set) lazy var addDocument = PaneButton("plus", "새 문서") { [weak self] in
        guard let self, let pane else { return }
        owner?.createTabDocument(in: pane)
    }

    override var isFlipped: Bool { true }

    init(pane: UUID? = nil) {
        self.pane = pane
        super.init(frame: .zero)
        preview.isHidden = true
        if pane != nil {
            registerForDraggedTypes([WorkspaceSidebar.dragType])
            addSubview(splitRight)
            addSubview(splitDown)
            addSubview(addDocument)
            addSubview(scrollIndicator)
        }
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    private func splitButton(_ symbol: String, _ split: PaneSplitCommand) -> PaneButton {
        PaneButton(symbol, split.command.title) { [weak self] in
            guard let self, let pane else { return }
            owner?.performPaneAction(split.action(for: pane))
        }
    }

    private func perform(_ action: PaneAction) {
        guard let owner, let pane else { return }
        if pane != owner.paneLayout.activePane { owner.performPaneAction(.activate(pane)) }
        guard pane == owner.paneLayout.activePane else { return }
        owner.performPaneAction(action)
    }

    func updateDocumentLabel() {
        guard let owner, let pane else { return }
        owner.paneView.tiles[pane]?.publication.configure(owner: owner, pane: pane)
        let label = owner.tabDocumentLabel(in: pane)
        if addDocument.toolTip != label { addDocument.show("plus", label) }
    }

    func render(_ group: PaneGroup, in owner: WorkspaceWindow, duplicates: [UUID: String]) {
        assert(group.id == pane)
        self.owner = owner
        updateDocumentLabel()
        let ids = Set(group.tabs.map(\.id))
        for (id, item) in tabs where !ids.contains(id) {
            item.removeFromSuperview()
            tabs[id] = nil
        }
        for tab in group.tabs {
            let header = tabs[tab.id] ?? PaneHeader(tab.id, in: owner.paneView, tab: true)
            if header.superview == nil {
                tabs[tab.id] = header
                addSubview(header, positioned: .below, relativeTo: preview)
            }
            header.showTab(tab, in: owner, duplicateTitle: duplicates[tab.id])
        }
        positionTabs()
    }

    override func layout() {
        super.layout()
        positionTabs()
    }

    func place(in strip: CGRect) {
        guard frame != strip else { return }
        frame = strip
        positionTabs()
    }

    func positionTabs(revealSelection: Bool = false) {
        guard let pane, let group = owner?.paneLayout.group(pane), bounds.width > 0 else { return }
        let inset = Self.inset
        let size = Self.buttonSize
        let right = bounds.maxX - inset - Self.toolsWidth
        splitRight.frame = CGRect(x: right, y: bounds.midY - size / 2, width: size, height: size)
        splitDown.frame = splitRight.frame.offsetBy(dx: size, dy: 0)
        addDocument.frame = splitDown.frame.offsetBy(dx: size, dy: 0)
        let grip = superview is WorkspacePaneTools ? Self.gripWidth : 0
        let space = max(0, right - 2 * inset - grip)
        // Keep both tabs reachable at the minimum pane width, including their close buttons.
        let count = min(group.tabs.count, max(space >= 2 * Self.minimumTabWidth ? 2 : 1, Int(space / 110)))
        let previous = viewport
        viewport.layout(group, count: count, revealSelection: revealSelection)
        let width = min(166, floor(space / CGFloat(max(1, count))))
        let top = PaneTabFrame.topInset
        var x = inset
        for (index, tab) in group.tabs.enumerated() {
            guard let header = tabs[tab.id] else { continue }
            header.isHidden = !viewport.visible.contains(index)
            guard !header.isHidden else { continue }
            header.frame = CGRect(x: x, y: top, width: width, height: max(0, bounds.height - top))
            x += width
        }
        let track = CGRect(x: inset, y: 0, width: x - inset, height: top)
        if previous != viewport || scrollIndicator.frame != track || revealSelection {
            scrollIndicator.dismiss()
            scrollIndicator.frame = track
        }
        // Keep the tab insertion marker and ⌘T menu next to the last visible tab.
        newTabAnchor = CGRect(x: x + inset, y: splitRight.frame.minY, width: size, height: size)
        let gap = right - x
        trailingSpace = gap > inset ? CGRect(x: x, y: bounds.minY, width: gap, height: bounds.height) : .zero
    }

    override func draw(_ dirtyRect: NSRect) {
        guard pane != nil else { return }
        NSColor.padoChrome.setFill()
        bounds.fill()
        NSColor.padoSeparator.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        let inSpace = trailingSpace.contains(convert(event.locationInWindow, from: nil))
        let previous = firstSpaceClick
        firstSpaceClick = inSpace && event.clickCount == 1 ? event.timestamp : nil
        if inSpace, event.clickCount == 2, let pane {
            // Closing a tab can expose empty space under the second click.
            if let previous, (0...NSEvent.doubleClickInterval).contains(event.timestamp - previous) {
                owner?.createTabDocument(in: pane)
            }
            return
        }
        if let toolbar = superview as? WorkspacePaneTools { toolbar.mouseDown(with: event) }
        else if let pane { owner?.performPaneAction(.activate(pane)) }
        else { super.mouseDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = PaneTabViewport.wheelDelta(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                              shift: event.modifierFlags.contains(.shift))
        guard delta != 0, !event.hasPreciseScrollingDeltas, event.phase.isEmpty, event.momentumPhase.isEmpty,
              NSEvent.pressedMouseButtons == 0,
              let window, let pane, let group = owner?.paneLayout.group(pane) else {
            super.scrollWheel(with: event)
            return
        }
        let location = event.window == nil ? window.convertPoint(fromScreen: event.locationInWindow)
                                           : event.locationInWindow
        let point = convert(location, from: nil)
        let track = scrollIndicator.frame
        guard bounds.contains(point), point.x >= track.minX, point.x < track.maxX,
              viewport.scroll(in: group, forward: delta < 0) else {
            super.scrollWheel(with: event)
            return
        }
        positionTabs()
        scrollIndicator.show(visible: viewport.visible, total: viewport.total)
    }

    override func swipe(with event: NSEvent) {
        guard abs(event.deltaX) > abs(event.deltaY) else {
            super.swipe(with: event)
            return
        }
        perform(.nextTab(event.deltaX < 0))
    }
}
