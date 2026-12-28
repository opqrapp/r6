import AppKit

extension WorkspaceWindow {
    private func tabDocumentTarget(in pane: UUID) -> (space: PaneWorkspace, source: WorkspaceEntry, path: String)? {
        guard let group = paneLayout.group(pane), let content = panes.contents[group.lastOpened],
              let source = content.space.byID[content.session.id], source.kind == .document else { return nil }
        let space = content.space
        let folder = source.parent == nil ? "최상위" : space.byID.navigationPath(source.parent)
        return (space, source, pathPrefix(for: space, includeSingle: true) + folder)
    }

    func tabDocumentLabel(in pane: UUID) -> String {
        guard let target = tabDocumentTarget(in: pane) else { return "새 문서를 만들 위치를 찾을 수 없습니다." }
        if target.space.access?.canOrganize == false {
            return "‘\(target.path)’에 새 문서를 만들 권한이 없습니다."
        }
        return "새 문서 · " + target.path
    }

    func createTabDocument(in pane: UUID) {
        guard !importing, window?.attachedSheet == nil, !panes.switching else { return }
        guard let target = tabDocumentTarget(in: pane), target.space.access?.canOrganize != false else {
            window?.subtitle = tabDocumentLabel(in: pane)
            return
        }
        guard paneLayout.tabs.count < PaneLayout.tabLimit else {
            window?.subtitle = "탭을 닫은 뒤 새 문서를 만들어 주세요."
            return
        }
        finding.opening = nil
        let added: WorkspaceEntry
        do {
            try saveCurrent()
            added = try target.space.store.createTabDocument(beside: target.source)
        } catch {
            window?.subtitle = "새 문서를 만들지 못했습니다. " + error.localizedDescription
            return
        }
        do {
            try openDocument(added.id, in: target.space, inPane: pane)
            assert(currentID == added.id && paneLayout.activePane == pane && space === target.space)
            // Switching workspaces can uncover the editor only after the previous comment panel closes.
            if let editor, window?.firstResponder !== editor { window?.makeFirstResponder(editor) }
            window?.subtitle = ""
        } catch {
            window?.subtitle = "‘\(target.path)  ›  \(added.name)’을 만들었지만 열지 못했습니다. " + error.localizedDescription
        }
    }
}
