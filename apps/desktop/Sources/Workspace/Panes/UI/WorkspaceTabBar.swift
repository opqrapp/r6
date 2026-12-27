import AppKit

/// The tab strip spans the window, independently of the comment panel and editor geometry.
final class WorkspaceTabBar: NSView {
    private weak var owner: WorkspaceWindow?
    private(set) var tabs: [UUID: PaneHeader] = [:]
    let preview = PanePreview()
    private(set) var dropBounds = CGRect.zero
    private let name = NSTextField(labelWithString: "")
    private let tools = NSStackView()
    private(set) lazy var plus = PaneButton("plus", "새 탭 (⌘T)") { [weak self] in
        self?.owner?.performPaneAction(.newTab)
    }
    private(set) lazy var list = PaneButton("chevron.down", "탭 및 패널 목록") { [weak self] in
        self?.owner?.paneView.showList()
    }
    private lazy var more = PaneButton("ellipsis", "더 보기") { [weak self] in self?.showMore() }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        name.textColor = .secondaryLabelColor
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.maximumNumberOfLines = 1
        preview.isHidden = true
        for view in [name, plus, tools, preview] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    private func showMore() {
        owner?.paneView.moreMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: more)
    }

    func install(for owner: WorkspaceWindow) {
        self.owner = owner
        let presence = owner.detail.presence
        let separator = NSBox()
        separator.boxType = .separator
        separator.heightAnchor.constraint(equalToConstant: 15).isActive = true
        tools.spacing = 4
        for view in [list, separator, owner.detail.comments, presence.avatars, presence.share, more] {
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
        let model = owner.paneLayout
        let ids = Set(model.tabs.map(\.id))
        for (id, item) in tabs where !ids.contains(id) {
            item.removeFromSuperview()
            tabs[id] = nil
        }
        let duplicates = owner.ambiguousTabNames()
        for tab in model.tabs {
            let header = tabs[tab.id] ?? PaneHeader(tab.id, in: owner.paneView, tab: true)
            if header.superview == nil {
                tabs[tab.id] = header
                addSubview(header, positioned: .below, relativeTo: preview)
            }
            header.showTab(tab, in: owner, duplicates: duplicates)
        }
        more.isEnabled = model.activePane != nil
        list.isEnabled = !model.tabs.isEmpty
        updateList(in: owner)
        positionTabs()
    }

    func updateStatus(in owner: WorkspaceWindow) {
        for tab in owner.paneLayout.tabs {
            tabs[tab.id]?.updateTabStatus(tab, in: owner)
        }
        updateList(in: owner)
    }

    private func updateList(in owner: WorkspaceWindow) {
        let failed = !owner.saves.failures.isEmpty && owner.paneLayout.panes.contains { id in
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
        positionTabs()
    }

    private func positionTabs() {
        guard let owner, bounds.width > 0 else { return }
        let model = owner.paneLayout
        let right = tools.frame.minX - 6
        let channel = AppChannel.current
        let prefix = channel == .prod ? "" : channel.rawValue.capitalized + " · "
        name.stringValue = prefix + owner.displayName
        name.toolTip = owner.window?.title
        // Keep space for the window controls and one tab regardless of the explorer width.
        let controls: CGFloat = 88
        let gap: CGFloat = 12
        let room = max(0, min(floor(bounds.width * 0.25), right - 174 - controls - gap))
        name.frame = CGRect(x: controls, y: 11, width: min(room, ceil(name.intrinsicContentSize.width)), height: 18)
        name.isHidden = room < 40
        let left = name.isHidden ? controls : name.frame.maxX + gap
        dropBounds = CGRect(x: left, y: 0, width: max(0, right - left), height: bounds.height)

        // Always leave a grip for the window next to the new-tab button.
        let space = max(0, dropBounds.width - 62)
        let count = min(model.tabs.count, max(1, Int(space / 110)))
        let selected = model.tabs.firstIndex { $0.id == model.activeTab?.id } ?? 0
        let start = max(0, min(selected - count / 2, model.tabs.count - count))
        let width = min(166, floor(space / CGFloat(max(1, count))))
        var x = left
        for (index, tab) in model.tabs.enumerated() {
            guard let header = tabs[tab.id] else { continue }
            header.isHidden = !(start..<(start + count)).contains(index)
            guard !header.isHidden else { continue }
            header.frame = CGRect(x: x, y: 6, width: width, height: bounds.height - 6)
            x += width
        }
        plus.frame = CGRect(x: x + 4, y: 7, width: 28, height: 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.black.withAlphaComponent(dark ? 0.37 : 0.085).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === name ? self : view
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
        else { window?.performDrag(with: event) }
    }

    override func swipe(with event: NSEvent) {
        guard abs(event.deltaX) > abs(event.deltaY) else {
            super.swipe(with: event)
            return
        }
        owner?.performPaneAction(.nextTab(event.deltaX < 0))
    }
}
