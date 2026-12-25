import AppKit

/// A cached editor keeps its own undo targets, selection and collapsed branches.
@MainActor
private final class DocumentSession {
    let id: String
    var revision: Int64
    let editor = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 680, height: 540))
    let undo = UndoManager()
    let scroll = NSScrollView()
    var dirty = false

    init(id: String, snapshot: WorkspaceSnapshot, store: WorkspaceStore) throws {
        self.id = id
        revision = snapshot.revision
        editor.workspaceID = store.id
        editor.resolveAsset = { [weak store] id in try? store?.assetURL(id) }
        try editor.loadWorkspace(snapshot.rows)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
    }
}

@MainActor
final class WorkspaceWindow: NSWindowController, NSWindowDelegate {
    let store: WorkspaceStore
    var lease: WorkspaceLease?
    let syncUI = WorkspaceSyncUI()
    let navigation: WorkspaceNavigation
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
    private var current: DocumentSession? { sessions.last }
    var currentID: String? { current?.id }
    var editor: OutlineEditor? { current?.editor }
    var onClose: (() -> Void)?
    private(set) var entries: [WorkspaceEntry] = []
    private var lastDocumentKey: String { "r6.document." + store.id }
    var activeEntry: WorkspaceEntry? { entries.first { $0.id == currentID } }

    init(store: WorkspaceStore) {
        self.store = store
        navigation = WorkspaceNavigation(store: store)
        panel = NavigationSidebar(name: store.name)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 690),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = WorktreeProfile.current == nil ? store.name : "\(AppChannel.current.name) · \(store.name)"
        window.contentMinSize = NSSize(width: 630, height: 340)
        sidebarItem = detail.install(in: window, for: self)
        connectNavigation()
        window.setContentSize(NSSize(width: 1000, height: 690))
        window.center()
        sidebar.onAction = { [weak self] action, entry in self?.performAction(action, entry) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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
        guard let entry = list.first(where: { $0.id == id && $0.kind == .document }) else {
            throw WorkspaceIssue("문서를 찾을 수 없습니다.")
        }
        let next: DocumentSession
        if !reload, let cached = sessions.first(where: { $0.id == id && $0.revision == entry.revision }) {
            next = cached
        } else {
            // Validate the destination before detaching the current editing and undo context.
            next = try DocumentSession(id: id, snapshot: store.load(id), store: store)
            next.editor.onWorkspaceChange = { [weak self, weak next] in
                guard let self, let next, self.current === next else { return }
                self.changed(next)
            }
            next.editor.onFocusChange = { [weak self, weak next] in
                guard let self, let next, self.current === next else { return }
                self.updateLocation()
            }
            next.editor.onOpenPart = { [weak self] part in self?.openAttachment(part) }
        }
        window?.makeFirstResponder(nil)
        body.subviews.forEach { $0.removeFromSuperview() }
        sessions.removeAll { $0.id == id }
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
        if !reload || reveal { panel.update(panel.pins) }
        refreshChrome(selectID: reveal ? id : nil)
        updateStatus()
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
        syncUI.stop()
        lease = nil
        onClose?()
    }
}

extension WorkspaceWindow: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleNavigation(_:)):
            item.title = sidebarItem?.isCollapsed == true ? "사이드바 보기" : "사이드바 가리기"
        case #selector(toggleContents(_:)):
            item.title = visiblePanel == .contents ? "폴더와 문서로 돌아가기" : "이 문서 목차"
            return editor != nil
        case #selector(toggleBranchPin(_:)):
            guard let row = editor?.workspaceRowID else { return false }
            item.title = navigation.pins.contains(.branch(row)) ? "이 가지를 바로가기에서 해제" : "이 가지를 바로가기에 추가"
        case #selector(revealCurrentDocument(_:)):
            return currentID != nil
        case #selector(toggleSync(_:)):
            item.title = syncUI.paused ? "동기화 재개" : "동기화 일시 정지"
            return syncUI.binding != nil
        case #selector(retrySync(_:)):
            return syncUI.binding != nil && !syncUI.paused
        default: break
        }
        return true
    }
}
