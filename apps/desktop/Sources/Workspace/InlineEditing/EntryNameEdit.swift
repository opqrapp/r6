import AppKit

/// A draft always targets the item or parent that started it, even after a tab change.
enum EntryNameEdit {
    case document(WorkspaceEntry?)
    case folder(WorkspaceEntry?)
    case rename(WorkspaceEntry)
    case copy(WorkspaceEntry)

    init?(_ action: WorkspaceAction, entry: WorkspaceEntry?) {
        switch action {
        case .newDocument: self = .document(entry)
        case .newFolder: self = .folder(entry)
        case .rename:
            guard let entry else { return nil }
            self = .rename(entry)
        default: return nil
        }
    }

    var parent: String? {
        switch self {
        case .document(let entry), .folder(let entry): return entry?.kind == .folder ? entry?.id : entry?.parent
        case .rename(let entry), .copy(let entry): return entry.parent
        }
    }

    var replacing: WorkspaceEntry? {
        if case .rename(let entry) = self { return entry }
        return nil
    }

    @MainActor
    func input(in owner: WorkspaceWindow, detail: String?) -> InlineNameEditor {
        switch self {
        case .folder:
            return InlineNameEditor(placeholder: "폴더 이름", symbol: "folder", detail: detail)
        case .document:
            return InlineNameEditor(placeholder: "문서 이름", symbol: "doc.text", detail: detail)
        case .rename(let entry):
            return InlineNameEditor(placeholder: "이름 변경", value: entry.name, symbol: "pencil", detail: detail)
        case .copy(let entry):
            let name = owner.suggested(entry.name + " 사본", parent: entry.parent)
            return InlineNameEditor(placeholder: "사본 이름", value: name, symbol: "doc.on.doc")
        }
    }

    func validate(_ name: String, in store: WorkspaceStore) throws {
        let entries = try store.entries()
        let stale = SidebarNameFailure.unavailable("대상이나 위치가 바뀌었습니다. 입력을 취소한 뒤 탐색기에서 위치를 다시 선택해 주세요.")
        if let parent, !entries.contains(where: { $0.id == parent && $0.kind == .folder }) { throw stale }
        switch self {
        case .rename(let entry), .copy(let entry):
            guard let current = entries.first(where: { $0.id == entry.id }),
                  current.kind == entry.kind, current.parent == entry.parent,
                  current.name == entry.name else { throw stale }
        case .folder(let entry), .document(let entry):
            if let entry, entry.kind == .folder,
               !entries.contains(where: { $0.id == entry.id && $0.parent == entry.parent }) { throw stale }
        }
        do { try WorkspaceStore.validateName(name, parent: parent, excluding: replacing?.id, in: entries) }
        catch let issue as WorkspaceIssue { throw SidebarNameFailure.invalidName(issue.localizedDescription) }
    }
}

extension WorkspaceWindow {
    func showEntryEditor() {
        editor?.finishComposition()
        showPanel(.pins)
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    func editEntryName(_ edit: EntryNameEdit, in choice: WorkspaceChoice? = nil, split: PaneSplit? = nil) {
        let restore = panelRestorer(for: .pins)
        let previousFocus = window?.firstResponder as? NSView
        let previousDocument = currentID
        let original = choice ?? sidebar.active.choice
        let localID = store.id
        showEntryEditor()
        let detail = choice.map { space in
            let profile = panel.explorerLibrary?.profile
            let group = profile?.organizations.first { $0.id == space.organizationID }
            let org = group.flatMap { profile?.organizationTitle($0) }
            return [org, space.name].compactMap { $0 }.joined(separator: "  ›  ")
        }
        let draft = edit.input(in: self, detail: detail)
        draft.onSubmit = { [weak self, weak draft] name in
            guard let self, let draft, sidebar.editing === draft else { return }
            if choice != nil || store.id != localID {
                guard split == nil, let app = finding.application, let original else {
                    draft.showSubmissionError(SidebarNameFailure.unavailable("원래 워크스페이스에서 다시 시도해 주세요."))
                    return
                }
                app.commitPreviewEdit(edit, name: name, in: original, from: self, draft: draft)
                return
            }
            do {
                try commitName(edit, name: name, split: split) { self.sidebar.finishEditing(draft) }
            } catch { draft.showSubmissionError(error) }
        }
        sidebar.editEntry(in: choice, parent: edit.parent, replacing: edit.replacing, editor: draft)
        guard sidebar.editing === draft, let cancel = draft.onCancel else { return }
        draft.onCancel = { [weak self, weak draft, weak previousFocus] in
            guard let draft else { return }
            cancel()
            guard let self, !draft.cancellingOnBlur, isPanelVisible(.pins),
                  currentID == previousDocument, store.id == localID else { return }
            restore()
            guard !isPanelVisible(.pins) else { return }
            if let previousFocus, previousFocus.window === window, !previousFocus.isHiddenOrHasHiddenAncestor {
                window?.makeFirstResponder(previousFocus)
            } else {
                window?.makeFirstResponder(editor)
            }
        }
    }

    func commitName(_ edit: EntryNameEdit, name: String, split: PaneSplit? = nil, didWrite: () -> Void) throws {
        guard canOrganize, sidebar.activeSpaceVisible else { throw AccountError.rejected(403) }
        guard !importing, window?.attachedSheet == nil else { throw SyncFailure.busy }
        let selected: String
        var openTab = false
        if case .document = edit {
            guard paneLayout.tabs.count < PaneLayout.tabLimit else {
                throw WorkspaceIssue("탭을 닫은 뒤 새 문서를 만들어 주세요.")
            }
            if let split {
                var layout = paneLayout
                guard layout.split(split.pane, adding: UUID(), toward: split.direction, in: paneView.paneBounds) else {
                    throw WorkspaceIssue("분할할 패널이 닫혔거나 공간이 부족합니다.")
                }
            }
            openTab = true
        }
        try edit.validate(name, in: store)
        if edit.replacing == nil, let current { try saveBeforeCreating(current) }
        if case .copy(let entry) = edit, let source = panes.session(for: entry.id), source !== current {
            try saveBeforeCreating(source)
        }
        switch edit {
        case .rename(let entry):
            if entry.name != name { try store.update(entry.id, name: name, parent: entry.parent) }
            selected = entry.id
        case .copy(let entry):
            let rows = try store.load(entry.id).rows.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
            selected = try store.create(.document, name: name, parent: edit.parent, rows: rows).id
        case .folder, .document:
            selected = try store.create(openTab ? .document : .folder, name: name, parent: edit.parent).id
        }

        // A subsequent failure to open a tab must never offer to submit the same write twice.
        didWrite()
        do {
            try refresh(selectID: selected)
            if openTab, let split {
                try openInPane(selected, at: split.pane, direction: split.direction)
            } else if openTab {
                try openPaneTab(selected)
            } else if case .copy = edit { try openDocument(selected) }
            else { window?.makeFirstResponder(sidebar.tree) }
        } catch { showError(error) }
    }

    private func saveBeforeCreating(_ session: DocumentSession) throws {
        do { try saveSession(session) }
        catch { throw SidebarNameFailure.save(self, session, error) }
    }
}
