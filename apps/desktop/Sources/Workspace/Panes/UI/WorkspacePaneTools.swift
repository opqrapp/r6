import AppKit

final class WorkspacePaneTools: NSView {
    private weak var owner: WorkspaceWindow?
    let emptyBar = WorkspaceTabBar()
    private let name = NSTextField(labelWithString: "")
    private let tools = NSStackView()
    private(set) lazy var list = PaneButton("chevron.down", "탭 및 패널 목록") { [weak self] in
        self?.owner?.paneView.showList()
    }
    private lazy var more = PaneButton("ellipsis", "더 보기") { [weak self] in self?.showMore() }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        name.font = .r6Font(ofSize: 13, weight: .medium)
        name.textColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingMiddle
        name.maximumNumberOfLines = 1
        addSubview(name)
        addSubview(tools)
        addSubview(emptyBar)
    }

    required init?(coder: NSCoder) { nil }

    func updateName(_ value: String) {
        name.stringValue = value
        name.toolTip = value
    }

    // A detached tab can return through the title area without blocking window drags.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === name || hit === emptyBar ? self : hit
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
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            tools.centerYAnchor.constraint(equalTo: centerYAnchor),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            tools.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.36)
        ])
        render(in: owner)
    }

    func render(in owner: WorkspaceWindow) {
        let empty = owner.paneLayout.activePane == nil
        emptyBar.isHidden = !empty
        more.isEnabled = !empty
        list.isEnabled = !empty
        updateList(in: owner)
    }

    func updateList(in owner: WorkspaceWindow) {
        let failed = !owner.saves.failures.isEmpty && owner.paneLayout.tabIDs.contains { id in
            guard let document = owner.panes.contents[id]?.session.id else { return false }
            return owner.saves.failures[document] != nil
        }
        let title = failed ? "탭 및 패널 목록 · 저장 실패" : "탭 및 패널 목록"
        guard list.toolTip != title else { return }
        list.show(failed ? "exclamationmark.triangle" : "chevron.down", title)
        list.contentTintColor = failed ? .systemRed : .secondaryLabelColor
    }

    override func layout() {
        super.layout()
        let start: CGFloat = 88 // Window controls.
        let width = max(0, tools.frame.minX - start - 6)
        emptyBar.frame = CGRect(x: start, y: 0, width: width, height: bounds.height)
        name.frame = CGRect(x: start, y: bounds.midY - 9, width: width, height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoChrome.setFill()
        bounds.fill()
        NSColor.padoSeparator.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
        else { window?.performDrag(with: event) }
    }
}
