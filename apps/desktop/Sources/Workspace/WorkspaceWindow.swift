import AppKit

@MainActor
final class WorkspaceWindow: NSWindowController, NSWindowDelegate {
    private(set) var store: WorkspaceStore
    var lease: WorkspaceLease?
    let finding = FindSession()
    let previews = WorkspacePreviews()
    var remoteID: String?
    private(set) var displayName: String
    let syncUI = WorkspaceSyncUI()
    let collaboration = WorkspaceCollaboration()
    private(set) var navigation: WorkspaceNavigation
    let rail = NavigationRail()
    let panel: NavigationSidebar
    let detail = WorkspaceDetail()
    lazy var commentUI = CommentController(owner: self)
    var sidebar: WorkspaceSidebar { panel.tree }
    private var body: NSView { detail.body }
    private(set) var sidebarItem: NSSplitViewItem?
    lazy var dock = SidebarDock(owner: self)
    private(set) var panes: WorkspacePanes
    var saves: PaneSaves { panes.saves }
    var detachedWindows: [WorkspaceWindow] = []
    var paneHistory = PaneHistory()
    private(set) var preservingPaneArchive = false
    var closedPanes: [ClosedPanes] = []
    var paneLayout = PaneLayout()
    let paneView = WorkspacePaneView()
    private(set) var paneNames = [String: String]()
    private(set) var paneEntries = [String: WorkspaceEntry]()
    var importing = false
    var onRevokedImport: (() -> Void)?
    var current: DocumentSession? { paneLayout.activeTab.flatMap { panes.contents[$0.id]?.session } }
    var currentID: String? { current?.id }
    // A refreshed sidebar can already list a newer revision than the visible editor.
    var currentRevision: Int64? { current?.revision }
    var editor: OutlineEditor? { paneLayout.activeTab.flatMap { panes.contents[$0.id]?.editor } }
    func textEditHint(at row: Int) -> CRDTEditHint? { current?.textEditHint(at: row) }

    var onClose: (() -> Void)?
    private(set) var entries: [WorkspaceEntry] = []

    func recordRevision(_ session: DocumentSession) {
        if let index = entries.firstIndex(where: { $0.id == session.id }) {
            entries[index].revision = session.revision
        }
    }

    func pageRenamed(_ session: DocumentSession, to title: String) {
        guard panes.session(for: session.id) === session,
              let index = entries.firstIndex(where: { $0.id == session.id }) else { return }
        entries[index].name = title
        publishEntries(entries)
        refreshChrome(selectID: nil)
    }

    private var lastDocumentKey: String { "r6.document." + store.id }
    var activeEntry: WorkspaceEntry? { entries.first { $0.id == currentID } }

    init(store: WorkspaceStore, sharing source: WorkspaceWindow? = nil) {
        assert(source == nil || source?.store === store)
        self.store = store
        panes = source?.panes ?? WorkspacePanes()
        displayName = store.name
        navigation = source?.navigation ?? WorkspaceNavigation(store: store)
        panel = NavigationSidebar(name: store.name)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 690),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        if let source {
            lease = source.lease
            remoteID = source.remoteID
            entries = source.entries
            panel.organizationID = source.panel.organizationID
        } else {
            panes.primary = self
        }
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
        displayName = name
        window?.title = AppChannel.current == .prod ? name : "\(AppChannel.current.name) · \(name)"
        paneView.toolbar.updateName(name)
        panel.updateName(name)
        syncUI.refreshName()
    }

    func start() throws {
        entries = try store.entries()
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
        refreshChrome(selectID: selectID)
    }

    private func publishEntries(_ list: [WorkspaceEntry]) {
        entries = list
        for other in paneWindows where other !== self {
            other.entries = list
            other.refreshPaneChrome()
        }
    }

    func refreshPaneChrome() { refreshChrome(selectID: currentID) }

    private func refreshChrome(selectID: String?) {
        let documents = entries.lazy.filter { $0.kind == .document }
        paneNames = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.name) })
        paneEntries = Dictionary(uniqueKeysWithValues: entries.lazy.map { ($0.id, $0) })
        for session in panes.sessions { session.editor.refreshPageTitles(paneNames) }
        if current != nil {
            paneView.render(in: self)
            updateStatus()
        } else { commentUI.updateTiles() }
        if selectID != nil { panel.list.deselectAll(nil) }
        if !store.hasPendingWrite { updateNavigation() }
        findContentChanged()
        sidebar.reload(entries, currentID: currentID, selectID: selectID)
    }

    func openDocument(_ id: String, reload: Bool = false, reveal: Bool = true, preview: Bool = false) throws {
        if reload || currentID != id { try saveCurrent() }
        if !reload, focusDocument(id, keep: !preview) {
            UserDefaults.standard.set(id, forKey: lastDocumentKey)
            return
        }
        if reload, let session = panes.session(for: id), session !== current { try saveSession(session) }
        let list = try store.entries()
        let next = try document(id, in: store, entries: list, reload: reload)
        try show(next, entries: list, reveal: reveal, preview: preview)
    }

    func document(_ id: String, in store: WorkspaceStore, entries: [WorkspaceEntry],
                  reload: Bool = false) throws -> DocumentSession {
        guard let entry = entries.first(where: { $0.id == id && $0.kind == .document }) else {
            throw WorkspaceIssue("문서를 찾을 수 없습니다.")
        }
        if !reload, self.store === store, let open = panes.session(for: id) { return open }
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
                      preview: Bool = false) throws {
        publishEntries(list)
        if let (_, tab) = panes.owner(of: next.id, preferring: self) {
            try replaceViews(with: next, resetting: tab)
            focusDocument(next.id, keep: !preview)
        } else {
            editor?.finishComposition()
            var layout = paneLayout
            guard preview ? layout.selectPreview() : layout.newTab(UUID()),
                  let id = layout.activeTab?.id else {
                throw WorkspaceIssue("탭을 닫은 뒤 문서를 다시 열어 주세요.")
            }
            try showContent(next, at: id, layout: layout)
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
        if paneWindows.count == 1 { try leaving() }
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
        saves.failures.removeAll()
        sidebar.shortcutDocument = nil
        navigation = WorkspaceNavigation(store: destination)
        store = destination
        lease = opened.lease
        remoteID = opened.binding.workspace
        entries = list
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
        do { try session.joinWrite(in: store) }
        catch WorkspaceStoreError.conflict { /* The copy preserves the conflicting edits. */ }
        let rows = try session.editor.workspaceRows().map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        let copy = try store.create(.document, name: name, parent: original.parent, rows: rows)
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
        for editor in paneLayout.tabIDs.compactMap({ panes.contents[$0]?.editor }) {
            if editor.isEditable != canEdit {
                if !canEdit { editor.finishComposition() }
                editor.isEditable = canEdit
            }
            configurePageCommand(in: editor)
        }
        if detail.canEdit != canEdit { commentUI.editingAccessChanged() }
        detail.canEdit = canEdit
        sidebar.canOrganize = canOrganize
        updateStatus()
    }
}
