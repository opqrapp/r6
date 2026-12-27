import AppKit

/// The visible panel owns selection. A collapsed panel leaves no button selected.
final class NavigationRail: NSView {
    let explorer = WorkspaceButton()
    let search = WorkspaceButton()
    let organizations = WorkspaceButton()
    let comments = WorkspaceButton()
    let settings = WorkspaceButton()
    private let unread = CommentBadge()
    private let selection = NSBox()
    private let invitationDot = NSBox()
    private let divider = NSBox()
    private weak var controller: WorkspaceWindow?
    private var collapseObservation: NSKeyValueObservation?

    override var isFlipped: Bool { true }

    func connect(to controller: WorkspaceWindow) {
        self.controller = controller
        selection.boxType = .custom
        selection.borderWidth = 0
        selection.cornerRadius = 9
        selection.fillColor = .controlAccentColor.withAlphaComponent(0.15)
        selection.setAccessibilityElement(false)
        divider.boxType = .separator
        addSubview(selection)
        addSubview(divider)
        func add(_ button: NSButton, _ symbol: String, _ title: String) {
            button.setButtonType(.toggle)
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.symbolConfiguration = .init(pointSize: 15, weight: .medium)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(activate(_:))
            addSubview(button)
        }
        add(explorer, "folder", "탐색기")
        add(search, "magnifyingglass", "찾기 (⌘K)")
        add(organizations, "building.2", "조직 관리")
        add(comments, "bubble.left", "댓글 보기")
        comments.addSubview(unread)
        add(settings, "gearshape", "설정 (⌘,)")
        invitationDot.boxType = .custom
        invitationDot.borderWidth = 0
        invitationDot.cornerRadius = 4
        invitationDot.fillColor = .controlAccentColor
        invitationDot.setAccessibilityElement(false)
        addSubview(invitationDot, positioned: .below, relativeTo: organizations)
        // Dragging the split divider can collapse the panel without a menu or button action.
        collapseObservation = controller.sidebarItem?.observe(\.isCollapsed, options: [.initial]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.refresh()
                guard let controller = self?.controller else { return }
                controller.panel.updateVisibility(controller.visiblePanel != nil)
            }
        }
    }

    func updateComments(open: Int, unread count: Int) {
        let symbol = open == 0 && count == 0 ? "bubble.left" : "bubble.left.fill"
        comments.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        comments.toolTip = "댓글 \(open)개 · 읽지 않은 멘션과 답글 \(count)개"
        comments.setAccessibilityLabel(comments.toolTip)
        unread.update(count)
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        divider.frame = NSRect(x: bounds.minX, y: 0, width: 1, height: bounds.height)
        var y: CGFloat = 6
        for button in [explorer, search, organizations, comments, settings] {
            if button === settings { y = bounds.maxY - 40 }
            button.frame = NSRect(x: bounds.midX - 17, y: y, width: 34, height: 34)
            if button === comments {
                let top = button.isFlipped ? 0 : button.bounds.height - unread.frame.height
                unread.setFrameOrigin(NSPoint(x: button.bounds.width - unread.frame.width, y: top))
            }
            if button.state == .on { selection.frame = button.frame }
            y += 40
        }
        invitationDot.frame = NSRect(x: organizations.frame.maxX - 8, y: organizations.frame.minY,
                                     width: 8, height: 8)
    }

    func refresh() {
        guard let controller else { return }
        let mode = controller.visiblePanel
        selection.isHidden = mode == nil
        func update(_ button: NSButton, _ selected: Bool) {
            button.state = selected ? .on : .off
            button.contentTintColor = selected ? .controlAccentColor : .secondaryLabelColor
            if selected { selection.frame = button.frame }
        }
        update(explorer, mode == .pins)
        update(search, mode == .search)
        organizations.isEnabled = controller.panel.explorerLibrary != nil
        let library = controller.panel.explorerLibrary
        let count = library?.offline == false ? library?.invitations.count ?? 0 : 0
        invitationDot.isHidden = count == 0
        let title = count == 0 ? "조직 관리" : "조직 관리 · 받은 초대 \(count)건"
        organizations.toolTip = title
        organizations.setAccessibilityLabel(title)
        update(organizations, mode == .organizations)
        update(comments, mode == .comments)
        update(settings, mode == .settings)
    }

    @objc private func activate(_ sender: NSButton) {
        if sender === settings {
            controller?.selectPanel(.settings)
        } else if sender === comments {
            controller?.selectPanel(.comments)
        } else if sender === organizations {
            controller?.selectPanel(.organizations)
        } else {
            controller?.selectPanel(sender === search ? .search : .pins)
        }
    }
}
