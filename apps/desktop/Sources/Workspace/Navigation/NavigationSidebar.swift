import AppKit

final class NavigationSidebar: SidebarColumn {
    enum Mode: String, CaseIterable, Codable { case pins, favorites, search, organizations, comments, settings }

    let tree: WorkspaceSidebar
    let favorites = FavoritesPanel()
    var list: NavigationList { favorites.list }
    let locate = ExplorerHeader.makeButton()
    let refresh = ExplorerHeader.makeButton()
    let shares = ExplorerHeader.makeButton()
    let organizations = OrganizationSidebar()
    let settings = SettingsSidebar()
    let find = FindPanel()
    var search: QuickMoveField { find.search }
    weak var explorerLibrary: WorkspaceLibrary?
    var organizationID: String?
    var activeOrganizationID: String?
    var onExplorerAction: ((WorkspaceExplorerAction) -> Void)?
    var onInlineAction: ((WorkspaceExplorerAction, @escaping (Error?) -> Void) -> Void)?

    func submitInline(_ action: WorkspaceExplorerAction, completion: @escaping (Error?) -> Void) {
        guard let onInlineAction else { completion(SyncFailure.busy); return }
        onInlineAction(action, completion)
    }

    private var mode = Mode.pins
    var isSearching: Bool { controller?.isPanelVisible(.search) ?? (mode == .search) }
    private(set) var pins: [SidebarDestination] = []

    init(name: String) {
        tree = WorkspaceSidebar(name: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        locate.image = NSImage(systemSymbolName: "scope", accessibilityDescription: nil)
        locate.toolTip = "탐색기에서 보기"
        locate.setAccessibilityLabel(locate.toolTip)
        shares.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        shares.contentTintColor = .controlAccentColor
        shares.isHidden = true
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        refresh.isHidden = true
        refresh.target = self
        refresh.action = #selector(refreshExplorer)
        shares.target = self
        shares.action = #selector(showShares)
        locate.target = self
        locate.action = #selector(locateDocument)
        favorites.toggle.target = self
        favorites.toggle.action = #selector(pinCurrent)
        tree.onOrganizationMenu = { [weak self] in self?.organizationMenu(for: $0) ?? NSMenu.r6Menu() }
        tree.onWorkspaceMenu = { [weak self] in self?.workspaceMenu(for: $0) ?? NSMenu.r6Menu() }
        find.panel = self
        list.panel = self
        organizations.panel = self
        settings.panel = self
        addSubview(tree)
        for view in [favorites, organizations, find, settings] {
            view.isHidden = true
            addSubview(view)
        }
        search.isHidden = true
        tree.onSelect = { [weak self] in self?.list.deselectAll(nil) }
    }

    required init?(coder: NSCoder) { nil }

    func content(_ mode: Mode) -> NSView? {
        switch mode {
        case .pins: tree
        case .favorites: favorites
        case .search: find
        case .organizations: organizations
        case .settings: settings
        case .comments: controller?.commentUI.inbox
        }
    }

    override func layout() {
        super.layout()
        if controller?.panel !== self { content(mode)?.frame = bounds }
    }

    func update(_ pins: [SidebarDestination]) {
        self.pins = pins
    }

    func render() {
        controller?.rail.refresh()
        shares.isHidden = shares.title.isEmpty
        refresh.isHidden = explorerLibrary == nil
        locate.superview?.needsLayout = true
        let current = controller?.currentTarget
        locate.isEnabled = current != nil
        favorites.update(pins, current: current)
        if isSearching { find.refreshScope() }
    }

    func updateName(_ name: String) {
        tree.name = name
    }

    @objc private func refreshExplorer() {
        onExplorerAction?(.refresh)
    }

    @objc private func locateDocument() { controller?.revealCurrentDocument(nil) }

    @objc private func pinCurrent() { controller?.toggleCurrentPin(nil) }

    func revealPin(_ target: SidebarTarget) {
        guard let controller, controller.isPanelVisible(.favorites),
              let row = pins.firstIndex(where: { $0.target == target }) else { return }
        controller.panelHost(.favorites).layoutSubtreeIfNeeded()
        list.scrollRowToVisible(row)
    }

    func movePin(_ target: SidebarTarget, to index: Int) {
        guard let controller, pins.indices.contains(index) else { return }
        controller.navigation.move(target, to: index)
        controller.updateNavigation()
        list.select(index)
    }

    func updateVisibility(_ mode: Mode, visible: Bool) {
        switch mode {
        case .pins:
            tree.isHidden = !visible
        case .favorites:
            favorites.isHidden = !visible
        case .organizations:
            organizations.isHidden = !visible
            if visible { organizations.configure() } else { organizations.suspend() }
        case .settings:
            settings.isHidden = !visible
            if visible { settings.refresh() } else { settings.dismissPopover() }
        case .comments:
            controller?.commentUI.inbox.isHidden = !visible
        case .search:
            find.isHidden = !visible
            search.isHidden = !visible
            if visible { find.start() } else { find.stop() }
        }
    }

    func show(_ mode: Mode) {
        if let controller, controller.panel === self { controller.showPanel(mode); return }
        guard self.mode != mode else { return }
        updateVisibility(self.mode, visible: false)
        self.mode = mode
        updateVisibility(mode, visible: true)
        needsLayout = true
    }

    func beginSearch() { controller?.showPanel(.search) }

    func endSearch() {
        if isSearching { controller?.dock.endSearch() }
    }

    func cancel() {
        if isSearching {
            endSearch()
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
