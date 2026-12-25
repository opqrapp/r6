import AppKit

/// A cached editor keeps its own undo targets, selection and collapsed branches.
@MainActor
final class DocumentSession {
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
