import AppKit

struct WorkspaceAutosave: Sendable {
    fileprivate let ticket = UUID()
    let source: OutlineRows
    let export: WorkspaceContent.Export
    let edits: WorkspaceEdits

    struct Prepared: Sendable {
        fileprivate let ticket: UUID
        let changes: WorkspaceSaveRequest.Changes
    }

    func changes() throws -> WorkspaceSaveRequest.Changes {
        if let splice = try WorkspaceSplice(edits: edits, source: source, export: export) {
            return .splice(splice)
        }
        return .full(try export.rows(source))
    }

    @concurrent
    func prepare() async throws -> Prepared {
        try Task.checkCancellation()
        let result = try changes()
        try Task.checkCancellation()
        return Prepared(ticket: ticket, changes: result)
    }
}

/// All views of this document share a committed tree, one undo history and one writer.
@MainActor
final class DocumentSession {
    let id: String
    var privateStore: WorkspaceStore?
    var isPrivateTab: Bool { privateStore != nil }
    var privateForm: PrivateTabForm?
    var privateActionPending = false {
        didSet {
            if isPrivateTab {
                for editor in editors { editor.isEditable = !privateActionPending }
            }
        }
    }

    func acceptPromotion(to store: WorkspaceStore, mapping: [String: String]) {
        precondition(isPrivateTab && !dirty)
        editor.workspace?.remapPrivateAssets(mapping)
        for view in editors {
            view.workspaceID = store.id
            view.resolveAsset = { [weak store] id in try? store?.assetURL(id) }
        }
        privateStore = nil
        revision = 1
    }

    private(set) var revision: Int64
    var onPageRename: ((String) -> Void)?
    let undo = UndoManager()
    struct View {
        let editor: OutlineEditor
        let scroll: NSScrollView
    }
    private var active: View
    private var views: [View]
    var editor: OutlineEditor { active.editor }
    var scroll: NSScrollView { active.scroll }
    var editors: [OutlineEditor] { views.map(\.editor) }
    var hasMultipleViews: Bool { views.count > 1 }

    func duplicateView(from source: OutlineEditor) throws -> View {
        guard let original = views.first(where: { $0.editor === source }) else {
            throw WorkspaceStoreError.conflict
        }
        source.finishComposition()
        guard source.canFollow else { throw SyncFailure.busy }
        let editor = OutlineEditor(frame: NSRect(origin: .zero, size: original.scroll.bounds.size))
        let view = View(editor: editor, scroll: editor.makeScrollView())
        editor.documentSession = self
        editor.textContainerInset = source.textContainerInset
        editor.openPane(from: source)
        views.append(view)
        assert(editor.outline === source.outline && editor.workspace === source.workspace)
        return view
    }

    func activate(_ target: OutlineEditor) {
        guard target !== editor, let next = views.first(where: { $0.editor === target }) else { return }
        editor.finishComposition()
        editor.endTypingGroup()
        active = next
    }

    func releaseView(_ target: OutlineEditor) {
        guard let index = views.firstIndex(where: { $0.editor === target }) else { return }
        target.finishComposition()
        target.endTypingGroup()
        // The last view stays with the session while it is in the recent document cache.
        guard hasMultipleViews else { return }
        views.remove(at: index)
        if editor === target { active = views[0] }
        target.documentSession = nil
    }

    // Once captured, later edits use the pending version as their starting point.
    private var edits = WorkspaceEdits()
    private var pending: UUID?
    private struct Write {
        let commit: WorkspaceCommit
        let store: WorkspaceStore
        let content: WorkspaceEdits?
    }
    private var write: Write?
    var dirty: Bool { write != nil || pending != nil || !edits.isEmpty }

    func changed(_ change: WorkspaceChange, from source: OutlineEditor? = nil) {
        let source = source ?? editor
        guard source.documentSession === self else { return }
        edits.record(change)
        for view in views where view.editor !== source {
            view.editor.reflect(change, from: source)
        }
        assert(views.allSatisfy { $0.editor.outline === source.outline && $0.editor.workspace === source.workspace })
        assert(dirty)
    }

    // While SQLite writes a snapshot, displayed anchors still use the preceding saved row.
    func textEditHint(at row: Int) -> CRDTEditHint? {
        guard let changed = edits.contentOnly else { return nil }
        guard let write else { return edits.hints[row] }
        guard let prior = write.content, let previous = prior.contentOnly else { return nil }
        guard previous.contains(row) else { return edits.hints[row] }
        guard changed.contains(row) else { return prior.hints[row] }
        guard let next = edits.hints[row] else { return nil }
        return prior.hints[row]?.followed(by: next)
    }

    private func contentChanges(_ indices: IndexSet) throws -> WorkspaceSaveRequest.Changes {
        let rows = try editor.workspaceRows(at: indices)
        assert(rows.count == indices.count)
        var hints: [String: CRDTEditHint] = [:]
        if !edits.hints.isEmpty {
            for (index, row) in zip(indices, rows) { hints[row.id] = edits.hints[index] }
        }
        return .content(rows, hints: hints)
    }

    private func capture() throws -> WorkspaceAutosave {
        // Superseding a pending snapshot invalidates all offsets based on it.
        if pending != nil { edits.record(.all) }
        return try WorkspaceAutosave(source: editor.outline.rows, export: editor.workspaceExport(), edits: edits)
    }

    func beginAutosave() throws -> WorkspaceAutosave? {
        guard write == nil else { throw WorkspaceStoreError.conflict }
        guard edits.contentOnly == nil || pending != nil else { return nil }
        let snapshot = try capture()
        pending = snapshot.ticket
        edits = WorkspaceEdits()
        return snapshot
    }

    func autosave(to store: WorkspaceStore) async throws {
        let prepared = try await beginAutosave()?.prepare()
        let commit = try submit(to: store, prepared: prepared)
        await commit.finished()
        // A cancelled task must still collect a write that reached SQLite.
        try finish(commit, in: store)
    }

    func submit(to store: WorkspaceStore, prepared: WorkspaceAutosave.Prepared?) throws -> WorkspaceCommit {
        try Task.checkCancellation()
        guard write == nil, store.id == editor.workspaceID else { throw WorkspaceStoreError.conflict }
        let changes: WorkspaceSaveRequest.Changes
        let submitted: WorkspaceEdits?
        if let prepared {
            guard pending == prepared.ticket else { throw CancellationError() }
            changes = prepared.changes
            submitted = nil
            pending = nil
        } else {
            guard pending == nil, let content = edits.contentOnly, !content.isEmpty else { throw CancellationError() }
            changes = try contentChanges(content)
            submitted = edits
            edits = WorkspaceEdits()
        }
        let request = WorkspaceSaveRequest(id: id, revision: revision, changes: changes)
        let commit = store.submit(request: request)
        write = Write(commit: commit, store: store, content: submitted)
        return commit
    }

    // A synchronous save can collect the same commit before the autosave task resumes.
    @discardableResult
    func finish(_ commit: WorkspaceCommit, in store: WorkspaceStore) throws -> Bool {
        guard let write, write.commit === commit else { return false }
        guard write.store === store else { throw WorkspaceStoreError.conflict }
        self.write = nil
        let receipt: WorkspaceCommit.Receipt
        do {
            receipt = try commit.wait()
        } catch {
            if let indices = write.content?.contentOnly, edits.contentOnly != nil {
                edits.record(.contentRows(indices))
            } else {
                edits.record(.all)
            }
            throw error
        }
        record(receipt.saved)
        if receipt.queued { store.onSyncQueued?() }
        return true
    }

    func joinWrite(in store: WorkspaceStore) throws {
        if let write { try finish(write.commit, in: store) }
    }

    func save(to store: WorkspaceStore) throws {
        try joinWrite(in: store)
        guard dirty else { return }
        guard store.id == editor.workspaceID else { throw WorkspaceStoreError.conflict }
        let changes: WorkspaceSaveRequest.Changes
        if pending == nil, let indices = edits.contentOnly {
            changes = try contentChanges(indices)
        } else {
            let snapshot = try capture()
            pending = nil
            changes = try snapshot.changes()
        }
        let result = try store.save(WorkspaceSaveRequest(id: id, revision: revision, changes: changes))
        edits = WorkspaceEdits()
        record(result)
    }

    private func record(_ saved: WorkspaceSaveResult) {
        revision = saved.revision
        if let title = saved.title { onPageRename?(title) }
    }

    // A metadata-only write leaves the open editor, selection and undo history intact.
    func recordDraftRevision(_ next: Int64) {
        guard isPrivateTab, !dirty, next > revision, next == revision + 1 else { return }
        revision = next
    }

    // Publish the replacement to every pane and to undo only after both writes succeed.
    func linkPage(_ page: WorkspaceEntry, in store: WorkspaceStore, tree: Outline,
                  row: Int, caret: OutlineEditor.Selection) throws {
        guard store.id == editor.workspaceID, editor.isEditable else { throw WorkspaceStoreError.conflict }
        try joinWrite(in: store)
        var staged = edits
        staged.record(pending == nil ? .content(row) : .all)
        let snapshot = try WorkspaceAutosave(source: tree.rows, export: editor.workspaceExport(), edits: staged)
        let request = try WorkspaceSaveRequest(id: id, revision: revision, changes: snapshot.changes())
        let result = try store.save(request, creating: page)
        pending = nil
        editor.replaceTree(tree, at: caret, name: "페이지 링크", contentRow: row)
        edits = WorkspaceEdits()
        record(result)
        assert(!dirty)
    }

    func receive(_ edit: RemoteEdit, from store: WorkspaceStore, revision next: Int64) throws {
        guard !dirty, id == edit.document, views.allSatisfy({ $0.editor.canFollow }) else { throw SyncFailure.busy }
        if try edit.replaceText(in: editors, from: store) {
            revision = next
        } else {
            let snapshot = try store.load(id)
            try edit.install(snapshot.rows, in: editors, from: store)
            revision = snapshot.revision
        }
    }

    init(id: String, snapshot: WorkspaceSnapshot, store: WorkspaceStore) throws {
        self.id = id
        revision = snapshot.revision
        let editor = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 680, height: 540))
        active = View(editor: editor, scroll: editor.makeScrollView())
        views = [active]
        undo.groupsByEvent = false
        undo.levelsOfUndo = 100
        editor.documentSession = self
        editor.workspaceID = store.id
        editor.resolveAsset = { [weak store] id in try? store?.assetURL(id) }
        try editor.loadWorkspace(snapshot.rows)
    }
}
