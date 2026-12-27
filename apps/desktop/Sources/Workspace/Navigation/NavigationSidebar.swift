import AppKit

final class NavigationSidebar: NSView {
    enum Mode { case pins, search, organizations, comments, settings }

    let explorer: ExplorerPanes
    var tree: WorkspaceSidebar { explorer.tree }
    var list: NavigationList { explorer.list }
    var refresh: WorkspaceButton { explorer.refresh }
    var shares: WorkspaceButton { explorer.shares }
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

    private(set) var mode = Mode.pins
    private var modeBeforeSearch = Mode.pins
    var isSearching: Bool { mode == .search }
    private var loadedPins: [SidebarDestination]?
    var pins: [SidebarDestination] { loadedPins ?? [] }
    weak var controller: WorkspaceWindow?

    override var isFlipped: Bool { true }

    init(name: String) {
        explorer = ExplorerPanes(name: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        refresh.target = self
        refresh.action = #selector(refreshExplorer)
        shares.target = self
        shares.action = #selector(showShares)
        explorer.locate.target = self
        explorer.locate.action = #selector(locateDocument)
        explorer.star.target = self
        explorer.star.action = #selector(pinCurrent)
        tree.onOrganizationMenu = { [weak self] in self?.organizationMenu(for: $0) ?? NSMenu.r6Menu() }
        tree.onWorkspaceMenu = { [weak self] in self?.workspaceMenu(for: $0) ?? NSMenu.r6Menu() }
        find.panel = self
        list.panel = self
        organizations.panel = self
        settings.panel = self
        addSubview(explorer)
        for view in [organizations, find, settings] {
            view.isHidden = true
            addSubview(view)
        }
        tree.onSelect = { [weak self] in self?.list.deselectAll(nil) }
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        switch mode {
        case .comments:
            if let comments = controller?.commentUI.panel, comments.superview === self { comments.frame = bounds }
        case .organizations: organizations.frame = bounds
        case .settings: settings.frame = bounds
        case .search: find.frame = bounds
        case .pins: explorer.frame = bounds
        }
    }

    func update(_ pins: [SidebarDestination]) {
        loadedPins = pins
    }

    func render() {
        organizations.isHidden = mode != .organizations
        settings.isHidden = mode != .settings
        find.isHidden = !isSearching
        search.isHidden = !isSearching
        explorer.isHidden = mode != .pins
        controller?.rail.refresh()
        needsLayout = true
        shares.isHidden = shares.title.isEmpty
        refresh.isHidden = explorerLibrary == nil
        guard mode == .pins, let controller, let loadedPins else { return }
        explorer.update(loadedPins, current: controller.currentTarget)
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
        guard let row = pins.firstIndex(where: { $0.target == target }) else { return }
        explorer.setOpen(explorer.pinHeader, true)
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

    func updateVisibility(_ visible: Bool) {
        if mode == .organizations {
            if visible { organizations.configure() } else { organizations.suspend() }
        } else if mode == .settings {
            if visible { settings.refresh() } else { settings.dismissPopover() }
        } else if mode == .comments {
            controller?.commentUI.setSidebarVisible(visible)
        }
    }

    func show(_ mode: Mode) {
        let leavingSearch = isSearching && mode != .search
        let enteringSearch = !isSearching && mode == .search
        if self.mode != mode { updateVisibility(false) }
        self.mode = mode
        if leavingSearch { find.stop() }
        render()
        if enteringSearch { find.start() }
        if leavingSearch { controller?.restoreAfterSearch() }
        updateVisibility(controller?.visiblePanel != nil)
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
