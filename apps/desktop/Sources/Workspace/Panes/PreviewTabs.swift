import AppKit

extension WorkspaceWindow {
    func openSidebarDocument(_ id: String, keepOpen: Bool, reveal: Bool = true) throws {
        if !keepOpen || currentID != id { try openDocument(id, reveal: reveal, preview: true) }
        if keepOpen, let tab = paneLayout.activeTab { keepTab(tab.id) }
    }

    func keepTab(_ id: UUID) {
        if paneLayout.keepTab(id) { paneView.tabBar.render(in: self) }
    }

    func keepPreview(for document: String) {
        guard let tab = paneLayout.previewTabID, let pane = paneLayout.previewPane,
              panes.contents[pane]?.session.id == document else { return }
        keepTab(tab)
    }
}
