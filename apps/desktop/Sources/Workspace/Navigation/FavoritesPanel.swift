import AppKit

/// This view keeps its own scroll position even when the explorer moves to another column.
final class FavoritesPanel: NSView {
    let list = NavigationList()
    let toggle = ExplorerHeader.makeButton()
    let hint = NSTextField(labelWithString: "＋로 현재 항목을 추가하세요")
    private let scroll = AppScrollView()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 88))
        setAccessibilityLabel("즐겨찾기")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        hint.font = .r6Font(ofSize: 12)
        hint.textColor = .padoSecondary
        hint.lineBreakMode = .byTruncatingTail
        addSubview(scroll)
        addSubview(hint)
        update([], current: nil)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ pins: [SidebarDestination], current: SidebarTarget?) {
        list.show(pins, current: current)
        scroll.isHidden = pins.isEmpty
        hint.isHidden = !pins.isEmpty
        toggle.isEnabled = current != nil
        let pinned = pins.contains { $0.target == current }
        let title = pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가"
        if toggle.toolTip != title {
            toggle.image = NSImage(systemSymbolName: pinned ? "minus" : "plus", accessibilityDescription: nil)
            toggle.toolTip = title
            toggle.setAccessibilityLabel(title)
        }
    }

    override func layout() {
        super.layout()
        let oldWidth = scroll.frame.width
        scroll.frame = bounds
        if oldWidth != scroll.frame.width { list.sizeLastColumnToFit() }
        hint.frame = NSRect(x: 10, y: 3, width: max(0, bounds.width - 20), height: SidebarLayout.rowHeight)
    }
}
