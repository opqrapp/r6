import AppKit

extension WorkspaceWindow {
    private func tabWorkspace(_ pane: UUID) -> PaneWorkspace? {
        guard let tab = paneLayout.group(pane)?.active else { return nil }
        return panes.contents[tab]?.space
    }

    func tabDocumentLabel(in pane: UUID) -> String {
        guard let target = tabWorkspace(pane) else { return "새 탭" }
        return "새 탭 · " + target.name + " · 저장 전에는 나만 볼 수 있습니다."
    }

    func createTabDocument(in pane: UUID) {
        guard !importing, window?.attachedSheet == nil, !panes.switching,
              let target = tabWorkspace(pane) else { return }
        guard paneLayout.tabs.count < PaneLayout.tabLimit else {
            window?.subtitle = "탭을 닫은 뒤 새 문서를 만들어 주세요."
            return
        }
        finding.opening = nil
        do {
            try saveCurrent()
            try target.sync.prepare()
            let added = try target.store.newPrivateTab()
            do {
                try target.reloadPrivateEntries()
                try openDocument(added.id, in: target, reveal: false, inPane: pane)
            } catch {
                try target.store.privateTabStore().removePrivateTab(added.id)
                try target.reloadPrivateEntries()
                throw error
            }
            assert(current?.isPrivateTab == true && currentID == added.id && paneLayout.activePane == pane)
            if let editor, window?.firstResponder !== editor { window?.makeFirstResponder(editor) }
            window?.subtitle = ""
        } catch {
            window?.subtitle = "새 탭을 열지 못했습니다. " + error.localizedDescription
        }
    }
}
