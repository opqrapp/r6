import AppKit

/// A strip only routes gestures to its own pane, even when another pane has focus.
final class WorkspaceTabBar: NSView {
    weak var owner: WorkspaceWindow?
    let pane: UUID?
    private(set) var tabs: [UUID: PaneHeader] = [:]
    let preview = PanePreview()
    var dropBounds: CGRect { bounds }
    private(set) var newTabAnchor = CGRect(x: 4, y: 6, width: 26, height: 26)

    private lazy var splitRight = PaneButton("rectangle.split.2x1", "오른쪽으로 분할") { [weak self] in
        self?.split(.right)
    }
    private lazy var splitDown = PaneButton("rectangle.split.1x2", "아래로 분할") { [weak self] in
        self?.split(.down)
    }

    override var isFlipped: Bool { true }

    init(pane: UUID? = nil) {
        self.pane = pane
        super.init(frame: .zero)
        preview.isHidden = true
        if pane != nil {
            addSubview(splitRight)
            addSubview(splitDown)
        }
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    private func split(_ direction: PaneDirection) {
        guard let pane else { return }
        owner?.performPaneAction(.split(pane, direction))
    }

    func menuAnchor(for direction: PaneDirection?) -> CGRect {
        guard let direction, pane != nil else { return newTabAnchor }
        return direction.verticalDivider ? splitRight.frame : splitDown.frame
    }

    private func perform(_ action: PaneAction) {
        guard let owner, let pane else { return }
        if pane != owner.paneLayout.activePane { owner.performPaneAction(.activate(pane)) }
        guard pane == owner.paneLayout.activePane else { return }
        owner.performPaneAction(action)
    }

    func render(_ group: PaneGroup, in owner: WorkspaceWindow, duplicates: Set<String>) {
        assert(group.id == pane)
        self.owner = owner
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
            header.showTab(tab, in: owner, duplicates: duplicates)
        }
        positionTabs()
    }

    override func layout() {
        super.layout()
        positionTabs()
    }

    func positionTabs() {
        guard let pane, let group = owner?.paneLayout.group(pane), bounds.width > 0 else { return }
        let inset: CGFloat = 4
        let size: CGFloat = 26
        let right = bounds.maxX - inset - 2 * size
        splitRight.frame = CGRect(x: right, y: bounds.midY - size / 2, width: size, height: size)
        splitDown.frame = splitRight.frame.offsetBy(dx: size, dy: 0)
        let space = max(0, right - 2 * inset)
        // Keep both tabs reachable at the minimum pane width, including their close buttons.
        let count = min(group.tabs.count, max(space >= 2 * 85 ? 2 : 1, Int(space / 110)))
        let selected = group.tabs.firstIndex { $0.id == group.active } ?? 0
        let start = max(0, min(selected - count / 2, group.tabs.count - count))
        let width = min(166, floor(space / CGFloat(max(1, count))))
        var x = inset
        for (index, tab) in group.tabs.enumerated() {
            guard let header = tabs[tab.id] else { continue }
            header.isHidden = !(start..<(start + count)).contains(index)
            guard !header.isHidden else { continue }
            header.frame = CGRect(x: x, y: 3, width: width, height: max(0, bounds.height - 3))
            x += width
        }
        // Keep the tab insertion marker and ⌘T menu next to the last visible tab.
        newTabAnchor = CGRect(x: x + inset, y: splitRight.frame.minY, width: size, height: size)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard pane != nil else { return }
        NSColor.padoChrome.setFill()
        bounds.fill()
        NSColor.padoSeparator.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if let pane { owner?.performPaneAction(.activate(pane)) }
        else { super.mouseDown(with: event) }
    }

    override func swipe(with event: NSEvent) {
        guard abs(event.deltaX) > abs(event.deltaY) else {
            super.swipe(with: event)
            return
        }
        perform(.nextTab(event.deltaX < 0))
    }
}
