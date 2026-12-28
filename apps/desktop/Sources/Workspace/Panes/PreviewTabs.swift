import AppKit

extension WorkspaceWindow {
    func openSidebarDocument(_ id: String, keepOpen: Bool, reveal: Bool = true) throws {
        try openDocument(id, reveal: reveal, preview: !keepOpen)
    }

    func keepTab(_ id: UUID) {
        if finding.tabs != nil && paneLayout.activeTab?.id == id {
            commitFindTab()
        } else if paneLayout.keepTab(id) {
            paneView.render(in: self)
        }
    }

    func keepPreview(for document: String) {
        guard let (owner, tab) = space.owner(of: document, preferring: self), owner === self else { return }
        keepTab(tab)
    }
}
