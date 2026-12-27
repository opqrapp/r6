import AppKit

extension SidebarMode {
    var sidebarTitle: String {
        switch self {
        case .pins: "탐색기"
        case .favorites: "즐겨찾기"
        case .search: "찾기"
        case .organizations: "조직 관리"
        case .comments: "댓글"
        case .settings: "설정"
        }
    }
}

extension SidebarSide {
    var sidebarTitle: String { self == .left ? "왼쪽" : "오른쪽" }
}

/// Panel controls are siblings of the grip so they never start a drag.
final class SidebarPanelHeader: NSView {
    let grip: SidebarButton
    private let close: PaneButton
    private let restore: PaneButton
    private let actions: [NSView]
    private var canRestore = false

    init(mode: SidebarMode, owner: WorkspaceWindow) {
        grip = SidebarButton(mode, header: true)
        grip.owner = owner
        close = PaneButton("xmark", mode.sidebarTitle + " 닫기") { [weak owner] in
            owner?.hidePanel(mode)
        }
        restore = PaneButton("rectangle.split.1x2", "이전 분할로 돌아가기") { [weak owner] in
            guard let owner else { return }
            owner.restorePanels(owner.sidebarLayout.side(of: mode))
        }
        let panel = owner.panel
        switch mode {
        case .pins: actions = [panel.locate, panel.shares, panel.refresh]
        case .favorites: actions = [panel.favorites.toggle]
        case .search: actions = panel.find.header.sidebarActions
        case .organizations: actions = panel.organizations.sidebarActions
        case .comments: actions = [owner.commentUI.panel.back, owner.commentUI.panel.resolve]
        case .settings: actions = []
        }
        super.init(frame: .zero)
        for view in [grip, restore, close] { addSubview(view) }
        for action in actions {
            if mode != .search && mode != .organizations {
                action.setFrameSize(NSSize(width: 21, height: SidebarColumn.headerHeight))
            }
            addSubview(action)
        }
        if mode == .comments { owner.commentUI.panel.attachHeader(self) }
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        guard let owner = grip.owner else { return }
        let side = owner.sidebarLayout.side(of: grip.mode)
        canRestore = owner.sidebarLayout.canRestore(side)
        let members = owner.sidebarLayout.visible(side)
        let names = members.map(\.sidebarTitle).joined(separator: " · ")
        let label = members.count > 1 ? names + " 함께 닫기" : grip.mode.sidebarTitle + " 닫기"
        if close.toolTip != label { close.show("xmark", label) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let visible = actions.filter { !$0.isHidden || grip.mode == .search }
        let reserved = visible.reduce(CGFloat.zero) { $0 + $1.frame.width }
        let start: CGFloat = 5
        close.frame = CGRect(x: bounds.maxX - 26, y: 0, width: 24, height: 24)
        restore.frame = close.frame.offsetBy(dx: -24, dy: 0)
        // Restore remains available in the title's context menu at narrow widths.
        restore.isHidden = !canRestore || restore.frame.minX - reserved - start < grip.fittingSize.width
        var x = restore.isHidden ? close.frame.minX : restore.frame.minX
        for view in visible.reversed() {
            x -= view.frame.width
            view.setFrameOrigin(CGPoint(x: x, y: (bounds.midY - view.frame.height / 2).rounded()))
        }
        grip.frame = CGRect(x: start, y: 0, width: max(0, x - start), height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoChrome.setFill()
        bounds.fill()
    }
}
