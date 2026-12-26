import AppKit

extension WorkspaceWindow {
    func configurePageCommand(in view: OutlineEditor) {
        guard canOrganize else {
            view.onCreatePage = nil
            return
        }
        view.onCreatePage = { [weak self, weak view] range in
            guard let self, let view, editor === view else { return }
            do { try createPage(replacing: range) }
            catch { showError(error) }
        }
    }

    func createPage(replacing range: NSRange) throws {
        guard canOrganize, !importing, let source = activeEntry, let session = current,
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

        let name = suggested("제목 없음", parent: source.parent)
        let page = WorkspaceEntry(id: UUID().uuidString, parent: source.parent, name: name,
                                  kind: .document, revision: 1)
        try content.withPageLink(to: page.id) { token in
            let tree = try editor.outline.copying()
            try tree.setText(row.text.replacingCharacters(in: command, with: token), at: line.row)
            let caret = OutlineEditor.Selection(row.id, local.location + token.utf16.count)
            try session.linkPage(page, in: store, tree: tree, row: line.row, caret: caret)
        }
        saves.cancel(source.id)
        didSave(session)
        try openDocument(page.id)
    }
}
