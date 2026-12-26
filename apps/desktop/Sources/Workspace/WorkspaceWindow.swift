import AppKit

@MainActor
final class WorkspaceWindow: NSWindowController, NSWindowDelegate {
    private(set) var store: WorkspaceStore
    var lease: WorkspaceLease?
    let previews = WorkspacePreviews()
    var remoteID: String?
    private(set) var displayName: String
    let syncUI = WorkspaceSyncUI()
    private(set) var navigation: WorkspaceNavigation
    let rail = NavigationRail()
    let panel: NavigationSidebar
    let detail = WorkspaceDetail()
    var sidebar: WorkspaceSidebar { panel.tree }
    private var body: NSView { detail.body }
    private var status: WorkspaceButton { detail.status }
    private(set) var sidebarItem: NSSplitViewItem?
    var temporarilyRevealed = false
    private var sessions: [DocumentSession] = []
    var importing = false
    private var autosave: Task<Void, Never>?
    private var current: DocumentSession? {
        guard let session = sessions.last, session.editor.workspaceID == store.id else { return nil }
        return session
    }
    var currentID: String? { current?.id }
    // A refreshed sidebar can already list a newer revision than the visible editor.
    var currentRevision: Int64? { current?.revision }
    var editor: OutlineEditor? { current?.editor }
    var onClose: (() -> Void)?
    private(set) var entries: [WorkspaceEntry] = []
    private var lastDocumentKey: String { "r6.document." + store.id }
    var activeEntry: WorkspaceEntry? { entries.first { $0.id == currentID } }

    init(store: WorkspaceStore) {
        self.store = store
        displayName = store.name
        navigation = WorkspaceNavigation(store: store)
        panel = NavigationSidebar(name: store.name)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 690),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        updateName(store.name)
        window.contentMinSize = NSSize(width: 630, height: 340)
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
        window?.title = WorktreeProfile.current == nil ? name : "\(AppChannel.current.name) · \(name)"
        panel.updateName(name)
    }

    func start() throws {
        entries = try store.entries()
        syncUI.start(in: self)
        let preferred = UserDefaults.standard.string(forKey: lastDocumentKey)
        let documents = entries.filter { $0.kind == .document }
        var message = "왼쪽에서 문서를 만들거나 기존 개요를 가져오세요."
        if let first = documents.first(where: { $0.id == preferred }) ?? documents.first {
            do {
                try openDocument(first.id)
                return
            } catch {
                // A single unreadable document must not lock the user out of the workspace.
                message = "‘\(first.name)’ 문서를 열 수 없습니다.\n\(error.localizedDescription)\n왼쪽에서 다른 문서를 선택하세요."
            }
        }
        showEmpty(message)
    }

    private func showEmpty(_ message: String) {
        body.subviews.forEach { $0.removeFromSuperview() }
        window?.initialFirstResponder = nil
        refreshChrome(selectID: nil)
        updateStatus()
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        let button = WorkspaceButton(title: "새 문서 만들기", target: self, action: #selector(newWorkspaceDocument(_:)))
        let hint = NSStackView(views: [label, button])
        hint.orientation = .vertical
        hint.spacing = 16
        hint.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(hint)
        NSLayoutConstraint.activate([hint.centerXAnchor.constraint(equalTo: body.centerXAnchor),
                                     hint.centerYAnchor.constraint(equalTo: body.centerYAnchor),
                                     hint.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor, constant: -32)])
    }

    func path(_ entry: WorkspaceEntry) -> String {
        var parts = [entry.name]
        var parent = entry.parent
        while let id = parent, parts.count <= entries.count, let folder = entries.first(where: { $0.id == id }) {
            parts.append(folder.name)
            parent = folder.parent
        }
        return parts.reversed().joined(separator: "  ›  ")
    }

    func refresh(selectID: String? = nil) throws {
        entries = try store.entries()
        refreshChrome(selectID: selectID)
    }

    private func refreshChrome(selectID: String?) {
        if selectID != nil { panel.list.deselectAll(nil) }
        updateNavigation()
        sidebar.reload(entries, currentID: currentID, selectID: selectID)
    }

    func openDocument(_ id: String, reload: Bool = false, reveal: Bool = true) throws {
        if id == currentID && !reload {
            if reveal { editor?.goHome(nil) }
            window?.makeFirstResponder(editor)
            return
        }
        try saveCurrent()
        let list = try store.entries()
        let next = try document(id, in: store, entries: list, reload: reload)
        show(next, entries: list, reveal: reveal)
    }

    private func document(_ id: String, in store: WorkspaceStore, entries: [WorkspaceEntry],
                          reload: Bool = false) throws -> DocumentSession {
        guard let entry = entries.first(where: { $0.id == id && $0.kind == .document }) else {
            throw WorkspaceIssue("문서를 찾을 수 없습니다.")
        }
        if !reload, let cached = sessions.first(where: {
            $0.editor.workspaceID == store.id && $0.id == id && $0.revision == entry.revision
        }) {
            cached.editor.resolveAsset = { [weak store] id in try? store?.assetURL(id) }
            return cached
        }
        let next = try DocumentSession(id: id, snapshot: store.load(id), store: store)
        next.editor.onWorkspaceChange = { [weak self, weak next] in
            guard let self, let next, self.current === next else { return }
            self.changed(next)
        }
        next.editor.onFocusChange = { [weak self, weak next] in
            guard let self, let next, self.current === next else { return }
            self.updateLocation()
        }
        next.editor.onOpenPart = { [weak self] part in self?.openAttachment(part) }
        return next
    }

    private func show(_ next: DocumentSession, entries list: [WorkspaceEntry], reveal: Bool) {
        let id = next.id
        window?.makeFirstResponder(nil)
        body.subviews.forEach { $0.removeFromSuperview() }
        sessions.removeAll { $0.id == id && $0.editor.workspaceID == store.id }
        sessions.append(next)
        // Only clean inactive documents may be evicted.
        if sessions.count > 8 { sessions.removeFirst() }
        entries = list
        next.scroll.frame = body.bounds
        next.scroll.autoresizingMask = [.width, .height]
        body.addSubview(next.scroll)
        window?.initialFirstResponder = next.editor
        window?.makeFirstResponder(next.editor)
        UserDefaults.standard.set(id, forKey: lastDocumentKey)
        navigation.visit(id)
        refreshChrome(selectID: reveal ? id : nil)
        updateStatus()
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
        try saveCurrent()
        try leaving()
        window?.makeFirstResponder(nil)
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
        if let next { show(next, entries: list, reveal: true) }
        else { showEmpty("왼쪽에서 문서를 만들거나 기존 개요를 가져오세요.") }
        if let entry, entry.kind == .file { performAction(.open, entry) }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { current?.undo }

    private func changed(_ session: DocumentSession) {
        session.dirty = true
        guard autosave == nil else { return }
        updateStatus()
        autosave = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            self.autosave = nil
            do { try self.saveCurrent(commitInput: false) }
            catch { self.updateStatus(error: error) }
        }
    }

    private func updateStatus(error: Error? = nil) {
        let dirty = current?.dirty == true
        window?.isDocumentEdited = dirty
        status.isHidden = current == nil
        status.title = error != nil ? "저장 실패 · 다시 시도" : (dirty ? "저장 대기 중" : "저장됨")
        status.contentTintColor = error == nil ? .secondaryLabelColor : .systemRed
        status.toolTip = error?.localizedDescription ?? "지금 저장"
    }

    func saveCurrent(commitInput: Bool = true) throws {
        guard let session = current else { return }
        if commitInput { session.editor.finishComposition() }
        autosave?.cancel()
        autosave = nil
        guard session.dirty else { return }
        do {
            session.revision = try store.save(session.id, revision: session.revision,
                                              rows: session.editor.workspaceRows())
            session.dirty = false
            if let index = entries.firstIndex(where: { $0.id == session.id }) {
                entries[index].revision = session.revision
            }
            updateStatus()
            updateNavigation()
        } catch {
            updateStatus(error: error)
            throw error
        }
    }

    /// The original remains untouched if another writer has saved first.
    func saveCopy(named name: String) throws {
        guard let session = current, let original = activeEntry else { return }
        session.editor.finishComposition()
        let rows = try session.editor.workspaceRows().map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        let copy = try store.create(.document, name: name, parent: original.parent, rows: rows)
        session.dirty = false
        try openDocument(copy.id)
    }

    @objc(saveDocument:) func saveWorkspace(_ sender: Any?) {
        do { try saveCurrent() } catch { showError(error) }
    }

    func prepareToClose() -> Bool {
        guard !importing else { return false }
        do {
            try saveCurrent()
            return true
        } catch {
            showError(error)
            return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { prepareToClose() }

    func windowWillClose(_ notification: Notification) {
        autosave?.cancel()
        previews.cancelAll()
        syncUI.stop()
        lease = nil
        onClose?()
    }
}
