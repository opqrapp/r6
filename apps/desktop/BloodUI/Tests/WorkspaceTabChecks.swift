#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func backgroundTabs(_ store: WorkspaceStore) throws {
        let secondary = try WorkspaceStore(url: store.url.deletingLastPathComponent()
            .appending(component: "other.r6workspace"), create: true)
        let doc = try secondary.create(.document, name: "공간이 다른 탭", parent: nil)
        let space = try OpenWorkspace(store: secondary, lease: WorkspaceLease(url: secondary.url),
                                      binding: SyncBinding(server: "", workspace: secondary.id))
        let cached = BackgroundSpace(workspace: space, tabs: TabStore(), worker: nil, drafts: nil, comments: nil)
        let handle = service.issueID()
        let marker = UUID()
        service.fileClipboard = DesktopClipboard(store: secondary.id, marker: marker, move: true,
                                                 items: [.init(entry: doc, rows: nil)])
        try check(String(decoding: call(63, text: marker.uuidString), as: UTF8.self) == "review")
        try check(secondary.entries().contains(doc))
        try call(63, text: UUID().uuidString, success: false)
        service.fileClipboard = nil
        cached.tabs.keys[handle] = doc.id
        cached.tabs.identifiers[doc.id] = handle
        let data = try service.reloadBackground(cached, id: handle)
        try check(!data.isEmpty && cached.tabs.documents[doc.id]?.revision == doc.revision)
        service.background[secondary.id] = cached
        let local = service.number(doc.id)
        try check(local != handle)
        service.updateEditing([handle])
        try check(cached.tabs.editing.contains(doc.id) && service.editing.isEmpty)
        service.retainTabs([handle])
        try check(!service.background.isEmpty)
        service.updateEditing([])
        service.retainTabs([local])
        try check(service.background.isEmpty && cached.tabs.documents.isEmpty)
    }
}
#endif
