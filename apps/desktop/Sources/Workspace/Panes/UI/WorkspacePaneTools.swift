import AppKit

final class WorkspacePaneTools: NSView {
    private weak var owner: WorkspaceWindow?
    let emptyBar = WorkspaceTabBar()
    var tabArea: CGRect { emptyBar.frame }
    private let tools = NSStackView()
    private(set) lazy var list = PaneButton("chevron.down", "탭 및 패널 목록") { [weak self] in
        self?.owner?.paneView.showList()
    }
    private lazy var more = PaneButton("ellipsis", "더 보기") { [weak self] in self?.showMore() }
    private(set) lazy var star = PaneButton("star", "즐겨찾기에 추가") { [weak self] in
        guard let owner = self?.owner, !owner.importing, owner.window?.attachedSheet == nil,
              !owner.panes.switching else { return }
        owner.toggleCurrentPin(nil)
    }
    override var isFlipped: Bool { true }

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
        func separator() -> NSBox {
            let line = NSBox()
            line.boxType = .separator
            line.heightAnchor.constraint(equalToConstant: 15).isActive = true
            return line
        }
        star.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        tools.spacing = 4
        for view in [list, separator(), presence.avatars, presence.share, more, separator(), star] {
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
        updateStar(in: owner)
    }

    func updateStar(in owner: WorkspaceWindow) {
        let target = owner.currentTarget
        star.isEnabled = target != nil
        let pinned = target.map(owner.navigation.pins.contains) == true
        let action = pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가"
        let help: String
        switch target {
        case .document(let id):
            help = (owner.paneNames[id] ?? "제목 없음") + " 문서를 " + action
        case .branch:
            let name = owner.editor?.focusedWorkspaceRow?.navigationTitle ?? "빈 행"
            help = String(name.prefix(120)) + " 가지를 " + action
        case nil:
            help = action
        }
        guard star.toolTip != help else { return }
        star.show(pinned ? "star.fill" : "star", help)
        star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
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
        let start: CGFloat = 88 // Window controls.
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

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
        else { window?.performDrag(with: event) }
    }
}
