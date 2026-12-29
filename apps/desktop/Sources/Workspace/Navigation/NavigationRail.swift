import AppKit

/// Keep the buttons alive when they move between the bottom corners of the window.
@MainActor
final class NavigationRail {
    let left = SidebarIconStrip(side: .left)
    let right = SidebarIconStrip(side: .right)
    let explorer = SidebarButton(.pins)
    let favorites = SidebarButton(.favorites)
    let search = SidebarButton(.search)
    let organizations = SidebarButton(.organizations)
    let comments = SidebarButton(.comments)
    let settings = SidebarButton(.settings)
    private let unread = CommentBadge()
    private let invitationDot = NSBox()
    private weak var controller: WorkspaceWindow?

    func connect(to controller: WorkspaceWindow) {
        self.controller = controller
        for mode in SidebarMode.allCases { button(mode).owner = controller }
        comments.addSubview(unread)
        invitationDot.boxType = .custom
        invitationDot.borderWidth = 0
        invitationDot.cornerRadius = 4
        invitationDot.fillColor = .controlAccentColor
        invitationDot.setAccessibilityElement(false)
        invitationDot.frame = CGRect(x: 21, y: 17, width: 8, height: 8)
        organizations.addSubview(invitationDot)
        refresh()
    }

    private func button(_ mode: SidebarMode) -> SidebarButton {
        switch mode {
        case .pins: explorer
        case .favorites: favorites
        case .search: search
        case .organizations: organizations
        case .comments: comments
        case .settings: settings
        }
    }

    func updateInbox(unread count: Int) {
        let symbol = count == 0 ? "tray" : "tray.fill"
        comments.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        comments.toolTip = "인박스 · 읽지 않은 대화 \(count)개"
        comments.setAccessibilityLabel(comments.toolTip)
        unread.update(count)
        let top = comments.isFlipped ? 0 : comments.bounds.height - unread.frame.height
        unread.setFrameOrigin(NSPoint(x: comments.bounds.width - unread.frame.width, y: top))
    }

    func refresh() {
        guard let controller else { return }
        for mode in SidebarMode.allCases {
            button(mode).showSelection(controller.isPanelVisible(mode))
        }
        left.show(controller.sidebarLayout.icons(.left).map(button),
                  sidebarVisible: !controller.sidebarModes(.left).isEmpty)
        right.show(controller.sidebarLayout.icons(.right).map(button),
                   sidebarVisible: !controller.sidebarModes(.right).isEmpty)
        let library = controller.panel.explorerLibrary
        organizations.isEnabled = library != nil
        let count = library?.offline == false ? library?.invitations.count ?? 0 : 0
        invitationDot.isHidden = count == 0
        let title = count == 0 ? "조직 관리" : "조직 관리 · 받은 초대 \(count)건"
        organizations.toolTip = title
        organizations.setAccessibilityLabel(title)
    }
}

final class SidebarIconStrip: NSView {
    private static let iconWidth: CGFloat = 30
    static let height: CGFloat = 28
    private static let padding: CGFloat = 6
    private let side: SidebarSide
    private var sidebarVisible = false
    private(set) var buttons: [SidebarButton] = []

    init(side: SidebarSide) {
        self.side = side
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityRole(.group)
        setAccessibilityLabel(side.sidebarTitle + " 사이드바 도구")
    }

    required init?(coder: NSCoder) { nil }

    // Six buttons fill the narrowest column. Keep their hit areas even when it closes.
    private var horizontalPadding: CGFloat {
        let paddedWidth = CGFloat(buttons.count) * Self.iconWidth + 3 * Self.padding
        return paddedWidth <= SidebarColumn.minimumWidth ? Self.padding : 0
    }

    var iconBounds: CGRect {
        let x = side == .left ? horizontalPadding : 2 * horizontalPadding
        return CGRect(x: x, y: 0, width: CGFloat(buttons.count) * Self.iconWidth, height: Self.height)
    }

    var innerDivider: CGRect {
        guard !sidebarVisible, !buttons.isEmpty else { return .zero }
        let x = side == .left ? bounds.maxX - horizontalPadding - 1 : horizontalPadding
        return CGRect(x: x, y: Self.padding, width: 1, height: Self.height - 2 * Self.padding)
    }

    override var intrinsicContentSize: NSSize {
        // Keep an empty drop target clear of the adjacent status bar controls.
        let width = buttons.isEmpty ? 40 : iconBounds.width + 3 * horizontalPadding
        assert(width <= SidebarColumn.minimumWidth)
        return NSSize(width: width, height: Self.height)
    }

    func show(_ icons: [SidebarButton], sidebarVisible: Bool) {
        if self.sidebarVisible != sidebarVisible {
            self.sidebarVisible = sidebarVisible
            needsDisplay = true
        }
        guard buttons != icons else { return }
        buttons = icons
        var x = iconBounds.minX
        for button in icons {
            if button.superview !== self { addSubview(button) }
            button.frame = NSRect(x: x, y: 0, width: Self.iconWidth, height: Self.height)
            x += Self.iconWidth
        }
        assert(x == iconBounds.maxX)
        invalidateIntrinsicContentSize()
        needsDisplay = true
        window?.recalculateKeyViewLoop()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !sidebarVisible, !buttons.isEmpty else { return }
        NSColor.padoInk.withAlphaComponent(0.03).setFill()
        iconBounds.insetBy(dx: -horizontalPadding, dy: 0).fill()
        NSColor.padoSecondary.withAlphaComponent(0.28).setFill()
        innerDivider.fill()
    }
}
