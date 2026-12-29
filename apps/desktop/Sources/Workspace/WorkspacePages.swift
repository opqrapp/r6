import AppKit

extension WorkspaceWindow {
    func configurePageCommand(in view: OutlineEditor, space: PaneWorkspace) {
        guard let session = view.documentSession, !session.isPrivateTab || space.draft(session.id) != nil,
              space.access?.canOrganize != false else {
            view.onCreatePage = nil
            return
        }
        view.onCreatePage = { [weak self, weak view] range in
            guard let self, let view, editor === view, let source = activeEntry else { return }
            let title = InlineNameEditor(placeholder: "새 페이지 제목", symbol: "doc.badge.plus")
            guard let panel = EditorInlinePanel(in: view, at: range.location, form: title,
                                                input: title.field, height: title.height) else { return }
            title.onHeightChange = { [weak panel] in panel?.reposition() }
            title.onCancel = { [weak panel, weak title] in panel?.close(refocus: title?.cancellingOnBlur != true) }
            title.onSubmit = { [weak panel, weak title] name in
                guard let panel else { return }
                do {
                    let (editor, index) = try panel.target()
                    guard let owner = editor.window?.windowController as? WorkspaceWindow, owner.editor === editor,
                          owner.currentID == source.id, owner.activeEntry?.parent == source.parent else {
                        throw WorkspaceIssue("원본 문서의 위치가 바뀌었습니다. 다시 선택해 주세요.")
                    }
                    try owner.createPage(named: name, replacing: NSRange(location: index, length: range.length))
                } catch { title?.showError(error.localizedDescription) }
            }
            title.focus()
        }
    }

    func createPage(named name: String, replacing range: NSRange) throws {
        guard canOrganize, !importing, let source = activeEntry, let session = current,
              !session.privateActionPending, session.isPrivateTab == source.isPrivateEntry,
              let editor, editor.canFollow, editor.isEditable, let content = editor.workspace,
              let length = editor.textStorage?.length, (0..<length).contains(range.location),
              range.length > 0, range.length <= length - range.location else {
            throw WorkspaceStoreError.invalidEntry
        }
        let line = editor.lines[editor.line(at: range.location)]
        let row = editor.outline.rows[line.row]
        let local = NSRange(location: range.location - line.start, length: range.length)
        guard let command = Range(local, in: row.text),
              "/page".hasPrefix(row.text[command].lowercased()) else { throw WorkspaceStoreError.invalidRows }

        guard name.count <= 255, !name.contains(where: \.isNewline) else {
            throw WorkspaceIssue("제목은 한 줄로 255자 이내로 입력해 주세요.")
        }
        let items = try store.explorerEntries()
        guard items.contains(where: {
            $0.id == source.id && $0.parent == source.parent && $0.isPrivateEntry == source.isPrivateEntry
        }) else { throw WorkspaceIssue("원본 문서의 위치가 바뀌었습니다. 다시 선택해 주세요.") }
        try WorkspaceStore.validateName(name, parent: source.parent, in: items)
        // The private store keeps its parent metadata separately from the document rows.
        let page = WorkspaceEntry(id: UUID().uuidString, parent: source.isPrivateEntry ? nil : source.parent,
                                  name: name, kind: .document, revision: 1,
                                  visibility: source.isPrivateEntry ? .draft : .workspace)
        try content.withPageLink(to: page.id) { token in
            let tree = try editor.outline.copying()
            try tree.setText(row.text.replacingCharacters(in: command, with: token), at: line.row)
            let caret = OutlineEditor.Selection(row.id, local.location + token.utf16.count)
            try session.linkPage(page, in: editingStore, tree: tree, row: line.row, caret: caret)
        }
        saves.cancel(source.id)
        didSave(session)
        // The link and title have already committed. Opening the page must not offer to submit again.
        editor.inlinePanel?.close(refocus: false)
        if source.isPrivateEntry { space.privateTabUpdates() }
        do {
            try openDocument(page.id)
            let caret = NSRange(location: name.utf16.count, length: 0)
            self.editor?.setSelectedRange(caret)
            self.editor?.scrollRangeToVisible(caret)
        } catch { showError(error) }
    }
}
