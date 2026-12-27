import AppKit

final class NavigationSidebar: NSVisualEffectView {
    enum Mode { case pins, search, organizations }

    let tree: WorkspaceSidebar
    let organizations = OrganizationSidebar()
    let find = FindPanel()
    var search: QuickMoveField { find.search }
    let list = NavigationList()
    private let scroll = NSScrollView()
    let refresh = WorkspaceButton()
    let shares = WorkspaceButton()
    weak var explorerLibrary: WorkspaceLibrary?
    var organizationID: String?
    var activeOrganizationID: String?
    var onExplorerAction: ((WorkspaceExplorerAction) -> Void)?
    private let title = NSTextField(labelWithString: "탐색기")
    private let section = WorkspaceButton()
    private let header = SidebarCell()
    private let disclosure = NSImageView()
    private let divider = NSBox()
    private let hint = NSTextField(labelWithString: "탭 오른쪽 ⋯에서 추가하세요")
    private var collapsed = false
    private(set) var mode = Mode.pins
    private var modeBeforeSearch = Mode.pins
    var isSearching: Bool { mode == .search }
    private(set) var pins: [SidebarDestination] = []
    weak var controller: WorkspaceWindow?

    override var isFlipped: Bool { true }

    init(name: String) {
        tree = WorkspaceSidebar(name: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        material = .sidebar
        blendingMode = .behindWindow
        updateName(name)
        title.font = .r6Font(ofSize: 14, weight: .semibold)
        refresh.isBordered = false
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        refresh.imagePosition = .imageOnly
        refresh.toolTip = "워크스페이스 새로 고침"
        refresh.setAccessibilityLabel(refresh.toolTip)
        refresh.target = self
        refresh.action = #selector(refreshExplorer)
        shares.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        shares.imagePosition = .imageLeading
        shares.isBordered = false
        shares.alignment = .left
        shares.font = .r6Font(ofSize: 12, weight: .medium)
        shares.contentTintColor = .controlAccentColor
        shares.title = ""
        shares.isHidden = true
        shares.target = self
        shares.action = #selector(showShares)
        tree.onOrganizationMenu = { [weak self] in self?.organizationMenu(for: $0) ?? NSMenu.r6Menu() }
        tree.onWorkspaceMenu = { [weak self] in self?.workspaceMenu(for: $0) ?? NSMenu.r6Menu() }
        find.panel = self
        list.panel = self
        organizations.panel = self
        organizations.isHidden = true
        section.isBordered = false
        section.isTransparent = true
        section.title = "바로가기"
        section.target = self
        section.action = #selector(toggleSection)
        header.showHeader(section.title, symbol: "star")
        header.setAccessibilityElement(false)
        header.setAccessibilityChildren([])
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        disclosure.setAccessibilityElement(false)
        divider.boxType = .separator
        divider.setAccessibilityElement(false)
        hint.font = .r6Font(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        // One accessible button covers the star, title and disclosure arrow.
        for view in [title, refresh, shares, find, header, disclosure, section,
                     scroll, hint, divider, tree, organizations] {
            addSubview(view)
        }
        tree.onSelect = { [weak self] in self?.list.deselectAll(nil) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if mode == .organizations {
            organizations.frame = bounds
            return
        }
        if isSearching {
            find.frame = bounds
            return
        }
        let w = bounds.width
        let h = bounds.height
        refresh.frame = NSRect(x: w - 36, y: 9, width: 26, height: 26)
        title.frame = NSRect(x: 14, y: 12, width: max(0, w - 52), height: 20)
        shares.frame = NSRect(x: 14, y: 40, width: max(0, w - 28), height: 25)
        let sectionY = shares.isHidden ? 42 : shares.frame.maxY + 5
        let left = SidebarLayout.leading
        section.frame = NSRect(x: left, y: sectionY, width: max(0, w - left - 12), height: SidebarLayout.rowHeight)
        disclosure.frame = NSRect(x: w - SidebarTree.disclosureInset - 8, y: section.frame.midY - 8,
                                  width: 16, height: 16)
        header.frame = NSRect(x: left, y: sectionY, width: max(0, disclosure.frame.minX - left),
                              height: section.frame.height)
        var y = section.frame.maxY
        let needed = list.numberOfRows > 0 ? list.rect(ofRow: list.numberOfRows - 1).maxY : 0
        let height = collapsed ? 0 : min(needed, max(0, h - y) * 0.45)
        scroll.frame = NSRect(x: 0, y: y, width: w, height: height)
        list.sizeLastColumnToFit()
        y += height
        if !hint.isHidden {
            let space = w - left - hint.intrinsicContentSize.width
            let inset = max(left, min(left + SidebarLayout.indent, space))
            hint.frame = NSRect(x: inset, y: y + 3, width: max(0, w - inset - left), height: 19)
            y += SidebarLayout.rowHeight
        }
        divider.frame = SidebarLayout.dividerFrame(width: w, top: y, gap: SidebarLayout.shortcutsGap)
        y += SidebarLayout.shortcutsGap
        tree.frame = NSRect(x: 0, y: y, width: w, height: max(0, h - y))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changedDensity = (frame.width < 230) != (newSize.width < 230)
        super.setFrameSize(newSize)
        if changedDensity && controller != nil { render() }
    }

    func update(_ pins: [SidebarDestination]) {
        self.pins = pins
    }

    func render() {
        guard let controller else { return }
        organizations.isHidden = mode != .organizations
        find.isHidden = !isSearching
        search.isHidden = !isSearching
        controller.rail.refresh()
        needsLayout = true
        for view in [title, header, disclosure, section, divider, tree] {
            view.isHidden = mode != .pins
        }
        shares.isHidden = mode != .pins || shares.title.isEmpty
        refresh.isHidden = mode != .pins || explorerLibrary == nil
        hint.isHidden = mode != .pins || !pins.isEmpty || collapsed
        scroll.isHidden = mode != .pins || pins.isEmpty || collapsed
        guard mode == .pins else { return }
        let symbol = collapsed ? "chevron.right" : "chevron.down"
        disclosure.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        section.toolTip = collapsed ? "바로가기 펼치기" : "바로가기 접기"
        section.setAccessibilityLabel(section.title)
        section.setAccessibilityExpanded(!collapsed)
        list.show(pins, current: controller.currentTarget, narrow: frame.width < 230)
    }

    func updateName(_ name: String) {
        tree.name = name
    }

    @objc private func refreshExplorer() {
        onExplorerAction?(.refresh)
    }

    @objc private func toggleSection() {
        collapsed.toggle()
        render()
    }

    func revealPin(_ target: SidebarTarget) {
        guard let row = pins.firstIndex(where: { $0.target == target }) else { return }
        collapsed = false
        render()
        if mode == .pins {
            layoutSubtreeIfNeeded()
            list.scrollRowToVisible(row)
        }
    }

    func movePin(_ target: SidebarTarget, to index: Int) {
        guard let controller, pins.indices.contains(index) else { return }
        controller.navigation.move(target, to: index)
        controller.updateNavigation()
        list.select(index)
    }

    func show(_ mode: Mode) {
        let leavingSearch = isSearching && mode != .search
        let enteringSearch = !isSearching && mode == .search
        if self.mode == .organizations && mode != .organizations { organizations.clear() }
        self.mode = mode
        if leavingSearch { find.stop() }
        render()
        if enteringSearch { find.start() }
        if leavingSearch { controller?.restoreAfterSearch() }
        if mode == .organizations { organizations.configure() }
    }

    func beginSearch() {
        if !isSearching { modeBeforeSearch = mode }
        show(.search)
    }

    func endSearch() {
        if isSearching { show(.pins) }
    }

    func cancel() {
        if isSearching {
            show(modeBeforeSearch)
            find.reset()
        }
        window?.makeFirstResponder(controller?.editor)
    }

    func activate(_ item: SidebarDestination, keepOpen: Bool = false) {
        guard let controller else { return }
        do {
            try controller.openDestination(item, keepOpen: keepOpen)
        } catch {
            controller.showError(error)
        }
    }
}
