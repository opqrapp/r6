import AppKit

@MainActor
final class WorkspaceWindow: NSWindowController, NSWindowDelegate {
    var space: PaneWorkspace
    var hostedSpaces = [String: PaneWorkspace]()
    var store: WorkspaceStore { space.store }
    var editingStore: WorkspaceStore { current?.privateStore ?? store }
    var lease: WorkspaceLease? {
        get { space.lease }
        set { space.lease = newValue }
    }
    let finding = FindSession()
    var commandPalette: CommandPalette?
    var shortcutEditor: ShortcutEditor?
    let commandChord = CommandChord()
    let previews = WorkspacePreviews()
    var remoteID: String? {
        get { space.remoteID }
        set { space.remoteID = newValue }
    }
    var displayName: String { space.name }
    lazy var syncUI = WorkspaceSyncUI(owner: self)
    let collaboration = WorkspaceCollaboration()
    var navigation: WorkspaceNavigation { space.navigation }
    let rail = NavigationRail()
    let panel: NavigationSidebar
    let detail = WorkspaceDetail()
    lazy var commentUI = CommentController(owner: self)
    var sidebar: WorkspaceSidebar { panel.tree }
    private var body: NSView { detail.body }
    private(set) var sidebarItem: NSSplitViewItem?
    lazy var dock = SidebarDock(owner: self)
    private(set) var panes: WorkspacePanes
    var saves: PaneSaves { space.saves }
    var detachedWindows: [WorkspaceWindow] = []
    var paneHistory = PaneHistory()
    private(set) var preservingPaneArchive = false
    var closedPanes: [ClosedPanes] = []
    var paneLayout = PaneLayout()
    let paneView = WorkspacePaneView()
    var paneNames: [String: String] { space.names }
    var paneEntries: [String: WorkspaceEntry] { space.byID }
    var importing = false
    var onRevokedImport: (() -> Void)?
    var current: DocumentSession? { paneLayout.activeTab.flatMap { panes.contents[$0.id]?.session } }
    var currentID: String? { current?.id }
    // A refreshed sidebar can already list a newer revision than the visible editor.
    var currentRevision: Int64? { current?.revision }
    var editor: OutlineEditor? { paneLayout.activeTab.flatMap { panes.contents[$0.id]?.editor } }
    func textEditHint(at row: Int) -> CRDTEditHint? { current?.textEditHint(at: row) }

    var onClose: (() -> Void)?
    var entries: [WorkspaceEntry] { space.entries }

    func pageRenamed(_ session: DocumentSession, to title: String) {
        let target = workspace(for: session)
        if session.isPrivateTab {
            target.privateTabUpdates()
            return
        }
        var list = target.entries
        guard let index = list.firstIndex(where: { $0.id == session.id }) else { return }
        list[index].name = title
        target.publish(list)
        for owner in target.windows { owner.refreshPaneChrome() }
    }

    private var lastDocumentKey: String { "r6.document." + store.id }
    var activeEntry: WorkspaceEntry? {
        currentID.flatMap { space.byID[$0] ?? space.draft($0) }
    }

    init(store: WorkspaceStore, sharing source: WorkspaceWindow? = nil) {
        assert(source == nil || source?.store === store)
        space = source?.space ?? PaneWorkspace(store: store)
        panes = source?.panes ?? WorkspacePanes()
        panel = NavigationSidebar(name: store.name)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 690),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        if let source {
            panel.organizationID = source.panel.organizationID
        } else {
            panes.primary = self
        }
        reconcileSpaces()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // Only the title strip handles window drags.
        window.isMovable = false
        updateName(source?.displayName ?? store.name)
        window.contentMinSize = NSSize(width: 630, height: 340)
        if let source { dock.inherit(from: source.dock) }
        sidebarItem = detail.install(in: window, for: self)
        connectNavigation()
        window.setContentSize(NSSize(width: 1000, height: 690))
        window.center()
        sidebar.onAction = { [weak self] action, entry in self?.performAction(action, entry) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateName(_ name: String) {
        space.name = name
        window?.title = AppChannel.current == .prod ? name : "\(AppChannel.current.name) · \(name)"
        panel.updateName(name)
        syncUI.refreshName()
    }

    func start() throws {
        space.publish(try store.entries())
        try space.reloadPrivateEntries()
        syncUI.start(in: self)
        if restorePaneArchive() { return }
        let preferred = UserDefaults.standard.string(forKey: lastDocumentKey)
        let documents = entries.filter { $0.kind == .document }
        var message = "탐색기에서 문서를 만들거나 기존 개요를 가져오세요."
        if let first = documents.first(where: { $0.id == preferred }) ?? documents.first {
            do {
                try openDocument(first.id, preview: true)
                if first.id == preferred { restoreSavedCaret() }
                return
            } catch {
                // A single unreadable document must not lock the user out of the workspace.
                message = "‘\(first.name)’ 문서를 열 수 없습니다.\n\(error.localizedDescription)\n탐색기에서 다른 문서를 선택하세요."
            }
        }
        showEmpty(message)
    }

    // Closing a whole account must not overwrite its merged layout with the last remaining window.
    func closePreservingPaneArchive() {
        preservingPaneArchive = true
        defer { preservingPaneArchive = false }
        close()
    }

    func showEmpty(_ message: String) {
        body.subviews.forEach { $0.removeFromSuperview() }
        detail.presence.didShowDocument()
        window?.initialFirstResponder = nil
        refreshChrome(selectID: nil)
        updateStatus()
        detail.showEmpty(message, for: self)
        commentUI.showDocument()
    }

    func refresh(selectID: String? = nil) throws {
        publishEntries(try store.entries())
        try space.reloadPrivateEntries()
        refreshChrome(selectID: selectID)
    }

    private func publishEntries(_ list: [WorkspaceEntry], in destination: PaneWorkspace? = nil) {
        let target = destination ?? space
        target.publish(list)
        for other in target.windows where other !== self {
            if other.space === target { other.refreshPaneChrome() }
            else { other.paneView.render(in: other) }
        }
    }

    func refreshPaneChrome() { refreshChrome(selectID: currentID) }

    private func refreshChrome(selectID: String?) {
        if current != nil {
            paneView.render(in: self)
            updateStatus()
        } else { commentUI.updateTiles() }
        if selectID != nil { panel.list.deselectAll(nil) }
        if !store.hasPendingWrite { updateNavigation() }
        findContentChanged()
        sidebar.reload(space.explorerEntries, currentID: currentID, selectID: selectID)
    }

    func openDocument(_ id: String, in destination: PaneWorkspace? = nil, reload: Bool = false,
                      reveal: Bool = true, preview: Bool = false, inPane pane: UUID? = nil) throws {
        let target = destination ?? space
        if target !== space || reload || currentID != id { try saveCurrent() }
        if !reload, focusDocument(id, in: target, keep: !preview) {
            UserDefaults.standard.set(id, forKey: "r6.document." + target.store.id)
            return
        }
        if reload, let session = panes.session(for: id, in: target), session !== current { try saveSession(session) }
        let list = try target.store.entries()
        let next = try document(id, in: target.store, entries: list, reload: reload)
        try target.sync.prepare()
        try show(next, entries: list, reveal: reveal, preview: preview, in: target, inPane: pane)
    }

    func document(_ id: String, in store: WorkspaceStore, entries: [WorkspaceEntry],
                  reload: Bool = false) throws -> DocumentSession {
        if !entries.contains(where: { $0.id == id }),
           let personal = try store.existingPrivateTabStore(),
           try personal.entries().contains(where: { $0.id == id }) {
            let source = try store.privateTabStore()
            let next = try DocumentSession(id: id, snapshot: source.load(id), store: source)
            next.privateStore = source
            return next
        }
        guard let entry = entries.first(where: { $0.id == id && $0.kind == .document }) else {
            throw WorkspaceIssue("문서를 찾을 수 없습니다.")
        }
        if !reload, self.store === store, let open = panes.session(for: id, in: space) { return open }
        let cached = reload ? nil : panes.cached(id, in: store)
        if let cached, cached.revision == entry.revision {
            cached.editor.resolveAsset = { [weak store] id in try? store?.assetURL(id) }
            return cached
        }
        let next = try DocumentSession(id: id, snapshot: store.load(id), store: store)
        if let cached { restorePosition(from: cached.editor, in: next.editor) }
        return next
    }

    private func show(_ next: DocumentSession, entries list: [WorkspaceEntry], reveal: Bool,
                      preview: Bool = false, in destination: PaneWorkspace? = nil, inPane pane: UUID? = nil) throws {
        let target = destination ?? space
        publishEntries(list, in: target)
        if let (_, tab) = target.owner(of: next.id, preferring: self) {
            try replaceViews(with: next, resetting: tab, in: target)
            focusDocument(next.id, in: target, keep: !preview)
        } else {
            editor?.finishComposition()
            var layout = paneLayout
            guard preview ? layout.selectPreview() : layout.newTab(UUID(), in: pane),
                  let id = layout.activeTab?.id else {
                throw WorkspaceIssue("탭을 닫은 뒤 문서를 다시 열어 주세요.")
            }
            try showContent(next, at: id, layout: layout, in: target)
        }
        UserDefaults.standard.set(next.id, forKey: lastDocumentKey)
        refreshChrome(selectID: reveal ? currentID : nil)
    }

    // The old editor stays attached until both the destination and the current save are valid.
    func changeWorkspace(to opened: OpenWorkspace, entry: WorkspaceEntry?, name: String,
                         leaving: () throws -> Void, configure: () -> Void) throws {
        guard !importing, window?.attachedSheet == nil else {
            throw WorkspaceIssue("가져오기나 편집 작업을 마친 뒤 다시 시도하세요.")
        }
        guard shortcutEditor?.canLeaveWorkspace() != false else {
            throw WorkspaceIssue("단축키 JSON 편집을 마친 뒤 다시 시도하세요.")
        }
        let destination = opened.store
        let list = try destination.entries()
        if let entry, !list.contains(where: { $0.id == entry.id && $0.kind == entry.kind }) {
            throw WorkspaceIssue("선택한 항목을 찾을 수 없습니다. 탐색기를 새로 고쳐 주세요.")
        }
        let preferred = entry?.kind == .document ? entry?.id
            : UserDefaults.standard.string(forKey: "r6.document." + destination.id)
        let documents = list.filter { $0.kind == .document }
        let selected = documents.first { $0.id == preferred } ?? documents.first
        let next = try selected.map { try document($0.id, in: destination, entries: list) }
        try saveForClose()
        commandPalette?.dismiss()
        shortcutEditor?.dismiss()
        commandChord.cancel()
        if space.windows.count == 1 { try leaving() }
        window?.makeFirstResponder(nil)
        if leavePaneWindows() {
            panes = WorkspacePanes()
            panes.primary = self
        } else {
            panes.leaveWorkspace()
        }
        paneHistory = PaneHistory()
        closedPanes.removeAll()
        paneLayout = PaneLayout()
        paneView.render(in: self)
        sidebar.shortcutDocument = nil
        collaboration.reset()
        space = PaneWorkspace(opened, name: name)
        reconcileSpaces()
        space.publish(list)
        try space.reloadPrivateEntries()
        updateName(name)
        window?.subtitle = ""
        syncUI.start(in: self)
        configure()
        if !restorePaneArchive(requested: entry?.kind == .document ? next : nil) {
            if let next { try show(next, entries: list, reveal: true, preview: true) }
            else { showEmpty("탐색기에서 문서를 만들거나 기존 개요를 가져오세요.") }
        }
        if let entry, entry.kind == .file { performAction(.open, entry) }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { current?.undo }

    /// The original remains untouched if another writer has saved first.
    func saveCopy(named name: String) throws {
        guard canOrganize else { throw AccountError.rejected(403) }
        guard let session = current, let original = activeEntry else { return }
        session.editor.finishComposition()
        saves.cancel(session.id)
        do { try session.joinWrite(in: editingStore) }
        catch WorkspaceStoreError.conflict { /* The copy preserves the conflicting edits. */ }
        let rows = try session.editor.workspaceRows().map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        let copy = try space.createExplorerDocument(name: name, parent: original.parent, rows: rows,
                                                    privateCopy: session.isPrivateTab)
        let list = try store.entries()
        let next = try document(copy.id, in: store, entries: list)
        if session.dirty {
            // Keep the rescued copy in this tab without re-submitting the stale source.
            try replaceViews(with: next, replacing: session)
            saves.failures[session.id] = nil
            publishEntries(list)
            refreshChrome(selectID: copy.id)
        } else {
            try show(next, entries: list, reveal: true)
        }
    }

    func setEditingAccess() {
        for id in paneLayout.tabIDs {
            guard let content = panes.contents[id] else { continue }
            let editor = content.editor
            let canEdit = content.session.isPrivateTab ? !content.session.privateActionPending : (content.space.access?.canEdit ?? true)
            if editor.isEditable != canEdit {
                editor.clearImageControls()
                if !canEdit {
                    editor.cancelImagePaste("편집 권한이 없어 이미지 붙여넣기를 취소했습니다.")
                    editor.finishComposition()
                }
                editor.isEditable = canEdit
                editor.selectionTools?.schedule()
            }
            configurePageCommand(in: editor, space: content.space)
        }
        if detail.canEdit != canEdit { commentUI.editingAccessChanged() }
        detail.canEdit = canEdit
        sidebar.canOrganize = canOrganize
        for tile in paneView.tiles.values { tile.tabBar.updateDocumentLabel() }
        updateStatus()
    }
}
