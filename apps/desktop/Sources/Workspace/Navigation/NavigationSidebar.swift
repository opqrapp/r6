import AppKit

final class NavigationSidebar: NSVisualEffectView {
    enum Mode { case pins, search, organizations }

    let tree: WorkspaceSidebar
    let organizations = OrganizationSidebar()
    let search = QuickMoveField()
    let list = NavigationList()
    private let scroll = NSScrollView()
    let organizationPicker = NSPopUpButton()
    let refresh = WorkspaceButton()
    let shares = WorkspaceButton()
    weak var explorerLibrary: WorkspaceLibrary?
    var organizationID: String?
    var activeOrganizationID: String?
    var onExplorerAction: ((WorkspaceExplorerAction) -> Void)?
    private let title = NSTextField(labelWithString: "빠른 이동")
    private let add = WorkspaceButton()
    private let section = WorkspaceButton()
    private let disclosure = NSImageView()
    private let hint = NSTextField(labelWithString: "경로 옆 별표로 추가하세요")
    private let listHeading = NSTextField(labelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "")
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
        organizationPicker.addItem(withTitle: "탐색기")
        organizationPicker.isBordered = false
        organizationPicker.font = .systemFont(ofSize: 14, weight: .semibold)
        organizationPicker.alignment = .left
        organizationPicker.cell?.lineBreakMode = .byTruncatingTail
        organizationPicker.setAccessibilityLabel("탐색기 조직")
        organizationPicker.target = self
        organizationPicker.action = #selector(selectOrganization)
        title.font = organizationPicker.font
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
        shares.font = .systemFont(ofSize: 12, weight: .medium)
        shares.contentTintColor = .controlAccentColor
        shares.title = ""
        shares.isHidden = true
        shares.target = self
        shares.action = #selector(showShares)
        tree.onWorkspaceMenu = { [weak self] in self?.workspaceMenu(for: $0) ?? NSMenu() }
        add.isBordered = false
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageOnly
        add.toolTip = "항목 추가"
        add.setAccessibilityLabel("항목 추가")
        add.target = self
        add.action = #selector(showAddMenu)
        search.panel = self
        list.panel = self
        organizations.panel = self
        organizations.isHidden = true
        section.isBordered = false
        section.font = .systemFont(ofSize: 12, weight: .semibold)
        section.alignment = .left
        section.title = "바로가기"
        section.contentTintColor = .secondaryLabelColor
        section.target = self
        section.action = #selector(toggleSection)
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        disclosure.setAccessibilityElement(false)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        listHeading.font = section.font
        listHeading.textColor = .secondaryLabelColor
        listHeading.lineBreakMode = .byTruncatingTail
        empty.font = .systemFont(ofSize: 13)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        // The full-width button above the decorative chevron handles both clicks.
        for view in [organizationPicker, refresh, shares, title, add, search, disclosure, section,
                     scroll, hint, empty, listHeading, tree, organizations] {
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
        let w = bounds.width
        let h = bounds.height
        organizationPicker.frame = NSRect(x: 10, y: 9, width: max(0, w - 80), height: 26)
        refresh.frame = NSRect(x: w - 64, y: 9, width: 26, height: 26)
        title.frame = NSRect(x: 14, y: 12, width: max(0, w - 28), height: 20)
        add.frame = NSRect(x: w - 36, y: 9, width: 26, height: 26)
        search.frame = NSRect(x: 12, y: 42, width: max(0, w - 24), height: 26)
        shares.frame = NSRect(x: 14, y: 40, width: max(0, w - 28), height: 25)
        let sectionY = shares.isHidden ? 42 : shares.frame.maxY + 5
        section.frame = NSRect(x: 16, y: sectionY, width: max(0, w - 28), height: 24)
        disclosure.frame = NSRect(x: w - SidebarTree.disclosureInset - 8, y: section.frame.midY - 8,
                                  width: 16, height: 16)
        let inTree = list.mode == .pins
        listHeading.frame = NSRect(x: 14, y: 79, width: max(0, w - 28), height: 19)
        var y = inTree ? section.frame.maxY : listHeading.frame.maxY + 3
        var height = max(0, h - y)
        if inTree {
            let needed = list.numberOfRows > 0
                ? list.rect(ofRow: list.numberOfRows - 1).maxY + list.rect(ofRow: 0).minY + 2 : 0
            height = collapsed ? 0 : min(needed, height * 0.45)
        }
        // Keep a visible keyboard selection in view without undoing a manual scroll.
        let row = list.selectedRow
        let keepVisible = isSearching && height < scroll.frame.height && row >= 0
            && scroll.documentVisibleRect.intersects(list.rect(ofRow: row))
        scroll.frame = NSRect(x: 0, y: y, width: w, height: height)
        list.sizeLastColumnToFit()
        if keepVisible { list.scrollRowToVisible(row) }
        empty.frame = NSRect(x: 12, y: y + 18, width: max(0, w - 24), height: 47)
        y += height
        if !hint.isHidden {
            hint.frame = NSRect(x: 14, y: y + 3, width: max(0, w - 28), height: 19)
            y += 26
        }
        if inTree {
            listHeading.frame.origin.y = y + 7
            y += 28
        }
        // A hidden tree keeps its previous viewport so switching modes won't lose the scroll position.
        if inTree { tree.frame = NSRect(x: 0, y: y, width: w, height: max(0, h - y)) }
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
        listHeading.isHidden = mode == .organizations
        controller.rail.refresh()
        needsLayout = true
        if mode == .organizations {
            for view in [organizationPicker, refresh, shares, title, add, search, disclosure, section,
                         scroll, hint, empty, tree] {
                view.isHidden = true
            }
            return
        }
        let items: [SidebarDestination]
        let query = isSearching ? search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if let term = query {
            items = controller.navigation.results(term, entries: controller.entries, pins: pins)
            listHeading.stringValue = term.isEmpty ? "최근 문서" : "검색 결과"
            empty.stringValue = term.isEmpty ? "최근에 연 문서가 없습니다." : "일치하는 제목이 없습니다."
        } else {
            items = pins
            listHeading.stringValue = explorerLibrary == nil ? "폴더와 문서" : "워크스페이스"
            let symbol = collapsed ? "chevron.right" : "chevron.down"
            disclosure.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        organizationPicker.isHidden = isSearching
        shares.isHidden = isSearching || shares.title.isEmpty
        refresh.isHidden = isSearching || explorerLibrary == nil
        add.isHidden = isSearching
        title.isHidden = !isSearching
        search.isHidden = !isSearching
        section.isHidden = isSearching
        disclosure.isHidden = isSearching
        hint.isHidden = isSearching || !pins.isEmpty || collapsed
        section.toolTip = isSearching ? nil : (collapsed ? "바로가기 펼치기" : "바로가기 접기")
        section.setAccessibilityLabel(section.title)
        section.setAccessibilityExpanded(!isSearching && !collapsed)
        tree.isHidden = isSearching
        scroll.isHidden = items.isEmpty || (!isSearching && collapsed)
        empty.isHidden = !isSearching || !items.isEmpty
        list.show(items, query: query, current: controller.currentTarget,
                  narrow: !isSearching && frame.width < 230)
    }

    func updateName(_ name: String) {
        tree.name = name
    }

    @objc private func selectOrganization() {
        guard let id = organizationPicker.selectedItem?.representedObject as? String,
              id != organizationID else { return }
        organizationID = id
        onExplorerAction?(.organization(id))
    }

    @objc private func refreshExplorer() {
        onExplorerAction?(.refresh)
    }

    @objc private func showAddMenu() {
        explorerAddMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: add.bounds.maxY), in: add)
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
        if self.mode == .organizations && mode != .organizations { organizations.clear() }
        self.mode = mode
        if leavingSearch { search.stringValue = "" }
        render()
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
        if isSearching { show(modeBeforeSearch) }
        window?.makeFirstResponder(controller?.editor)
    }

    func activate(_ item: SidebarDestination) {
        guard let controller else { return }
        do {
            try controller.openDestination(item)
        } catch {
            controller.showError(error)
        }
    }
}
