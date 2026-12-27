import AppKit

extension WorkspaceWindow {
    /// Keep the current search, options, and result list separate from the pasted URL.
    func editDocumentLink(open: @escaping (DocumentLink, @escaping (Error?) -> Void) -> Void) {
        let find = panel.find
        let previous = visiblePanel
        editor?.finishComposition()
        if sidebarItem?.isCollapsed == true {
            temporarilyRevealed = true
            sidebarItem?.isCollapsed = false
        }
        panel.beginSearch()
        if let draft = find.linkEditor {
            window?.contentView?.layoutSubtreeIfNeeded()
            draft.focus()
            return
        }
        let draft = InlineNameEditor(placeholder: "문서 링크 붙여넣기", symbol: "link",
                                     detail: "현재 계정에서 접근할 수 있는 문서만 열립니다.")
        draft.onHeightChange = { [weak find] in find?.needsLayout = true }
        draft.onCancel = { [weak self, weak draft] in
            guard let self, let draft, panel.find.linkEditor === draft else { return }
            panel.find.linkEditor = nil
            guard !draft.cancellingOnBlur, panel.isSearching else { return }
            if previous == .search {
                window?.makeFirstResponder(panel.search)
            } else {
                panel.show(previous ?? .pins)
                window?.makeFirstResponder(editor)
            }
        }
        draft.onSubmit = { [weak self, weak draft] value in
            guard let self, let draft, panel.find.linkEditor === draft else { return }
            guard let url = URL(string: value), let link = DocumentLink(url) else {
                draft.showError("이 앱에서 열 수 없는 문서 링크입니다. 복사한 주소를 확인하세요.")
                return
            }
            draft.isBusy = true
            open(link) { [weak self, weak draft] error in
                guard let self, let draft, panel.find.linkEditor === draft else { return }
                if let error {
                    draft.showError(error.localizedDescription)
                } else {
                    panel.find.linkEditor = nil
                    if previous != .search && panel.isSearching && panel.search.currentEditor() == nil {
                        panel.show(previous ?? .pins)
                    }
                }
            }
        }
        find.linkEditor = draft
        window?.contentView?.layoutSubtreeIfNeeded()
        draft.focus()
    }
}
