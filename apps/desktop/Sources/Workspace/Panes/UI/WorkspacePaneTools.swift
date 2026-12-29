import AppKit

/// The empty title area moves the window in every column.
class WorkspaceTitlebar: NSView {
    static let height: CGFloat = 40
    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
        else { window?.performDrag(with: event) }
    }
}

final class WorkspacePaneTools: WorkspaceTitlebar {
    private weak var owner: WorkspaceWindow?
    let emptyBar = WorkspaceTabBar()
    var tabArea: CGRect { emptyBar.frame }
    private let tools = NSStackView()
    private lazy var toolsTrailing = tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
    private(set) lazy var list = PaneButton("chevron.down", "탭 및 패널 목록") { [weak self] in
        self?.owner?.paneView.showList()
    }
    private lazy var more = PaneButton("ellipsis", "더 보기") { [weak self] in self?.showMore() }

    init() {
        super.init(frame: .zero)
        addSubview(tools)
        addSubview(emptyBar)
    }

    required init?(coder: NSCoder) { nil }

    // A detached tab can return through the title area without blocking window drags.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === emptyBar ? self : hit
    }

    private func showMore() {
        owner?.paneView.moreMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: more)
    }

    func install(for owner: WorkspaceWindow) {
        self.owner = owner
        emptyBar.owner = owner
        let presence = owner.detail.presence
        let separator = NSBox()
        separator.boxType = .separator
        // An unconstrained separator can take the entire unused width of the tab strip.
        separator.widthAnchor.constraint(equalToConstant: 1).isActive = true
        separator.heightAnchor.constraint(equalToConstant: 15).isActive = true
        tools.spacing = 4
        for view in [list, separator, presence.avatars, presence.share, more] {
            if let button = view as? NSButton {
                button.widthAnchor.constraint(equalToConstant: 26).isActive = true
                button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            }
            tools.addArrangedSubview(view)
        }
        tools.translatesAutoresizingMaskIntoConstraints = false
        // At the 320 pt minimum, three buttons, the divider, four gaps and
        // the compact participant list need 3 × 26 + 1 + 4 × 4 + 45 = 140 pt.
        let preferredWidth = tools.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.44)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            tools.centerYAnchor.constraint(equalTo: centerYAnchor),
            toolsTrailing,
            preferredWidth
        ])
        render(in: owner)
    }

    func updateSidebarInsets(accountSpace: CGFloat) {
        toolsTrailing.constant = -max(10, accountSpace + 6)
        needsLayout = true
    }

    func render(in owner: WorkspaceWindow) {
        let empty = owner.paneLayout.activePane == nil
        emptyBar.isHidden = !empty
        more.isEnabled = !empty
        list.isEnabled = !empty
        updateList(in: owner)
    }

    func updateList(in owner: WorkspaceWindow) {
        let failed = owner.paneLayout.tabs.contains { PaneTabStatus.status($0, in: owner) == .failed }
        let title = failed ? "탭 및 패널 목록 · 저장 실패" : "탭 및 패널 목록"
        guard list.toolTip != title else { return }
        list.show(failed ? "exclamationmark.triangle" : "chevron.down", title)
        list.contentTintColor = failed ? .systemRed : .secondaryLabelColor
    }

    override func layout() {
        super.layout()
        // The left sidebar already occupies the space behind the window controls.
        let start: CGFloat = owner?.sidebarModes(.left).isEmpty == false ? 0 : 88
        let width = max(0, tools.frame.minX - start - 6)
        let area = CGRect(x: start, y: 0, width: width, height: bounds.height)
        if area != tabArea {
            emptyBar.frame = area
            owner?.paneView.needsLayout = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoChrome.setFill()
        bounds.fill()
        NSColor.padoSeparator.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}
