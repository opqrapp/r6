import AppKit
import UniformTypeIdentifiers

extension WorkspaceWindow {
    func suggested(_ base: String, parent: String?) -> String {
        let existing = Set(space.explorerEntries.lazy.filter { $0.parent == parent }.map { $0.name.workspaceNameKey })
        return WorkspaceStore.availableName(base, excluding: existing)
    }

    private func choose(_ title: String, options: [String], button: String) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 310, height: 28))
        menu.font = .r6Font()
        for option in options { menu.menu?.addItem(withTitle: option, action: nil, keyEquivalent: "") }
        menu.selectItem(at: 0)
        alert.accessoryView = menu
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn, options.indices.contains(menu.indexOfSelectedItem) else {
            return nil
        }
        return menu.indexOfSelectedItem
    }

    func showError(_ error: Error) {
        if case WorkspaceStoreError.conflict = error, let entry = activeEntry {
            let alert = NSAlert()
            alert.messageText = "다른 곳에서 문서를 저장했습니다"
            alert.informativeText = "편집한 내용을 새 문서로 보관하거나 현재 화면에서 계속 편집할 수 있습니다."
            alert.addButton(withTitle: "사본 저장")
            alert.addButton(withTitle: "계속 편집")
            if alert.runModal() == .alertFirstButtonReturn {
                do { try saveCopy(named: suggested(entry.name + " 사본", parent: entry.parent)) }
                catch { NSAlert(error: error).runModal() }
            }
        } else {
            NSAlert(error: error).runModal()
        }
    }

    @objc func newWorkspaceDocument(_ sender: Any?) { addToSelection(.newDocument) }
    @objc func newWorkspaceFolder(_ sender: Any?) { addToSelection(.newFolder) }
    @objc func addFile(_ sender: Any?) { addToSelection(.addFile) }
    @objc func importOutline(_ sender: Any?) { addToSelection(.importOutline) }

    private func addToSelection(_ action: WorkspaceAction) {
        guard canAddToSelection else {
            showError(WorkspaceIssue("항목을 추가할 워크스페이스의 문서를 먼저 열어 주세요."))
            return
        }
        performAction(action, sidebar.selection)
    }

    func performAction(_ action: WorkspaceAction, _ entry: WorkspaceEntry?) {
        guard canOrganize || action.opensEntry || action == .togglePin else { NSSound.beep(); return }
        let parent = entry?.kind == .folder ? entry?.id : entry?.parent
        do {
            switch action {
            case .newDocument, .newFolder, .rename:
                if let edit = EntryNameEdit(action, entry: entry) { editEntryName(edit) }
            case .open, .keepOpen:
                if let entry, entry.kind == .document {
                    try openSidebarDocument(entry.id, keepOpen: action == .keepOpen)
                } else if let entry {
                    openAttachment(.init(type: .link, fileID: entry.id, name: entry.name))
                }
            case .togglePin:
                if let entry, entry.kind == .document { togglePin(.document(entry.id)) }
            case .move:
                if let entry { try move(entry) }
            case .deleteDraftFolder:
                if let entry { try confirmDraftFolderDeletion(entry) }
            case .addFile, .replaceFile:
                guard entry?.isPrivateEntry != true else { throw WorkspaceIssue("초안 폴더에는 문서만 만들 수 있습니다.") }
                let target = space
                guard let source = chooseFile(action == .addFile ? "파일 추가" : "파일 교체") else { return }
                guard space === target, canOrganize else { throw AccountError.rejected(403) }
                try saveCurrent()
                importAsset(source) { [self] asset in
                    guard space === target, canOrganize else { throw AccountError.rejected(403) }
                    if action == .replaceFile, let entry {
                        try store.replaceFile(entry.id, assetID: asset)
                        try refresh(selectID: entry.id)
                    } else {
                        let name = suggested(source.lastPathComponent, parent: parent)
                        let file = try store.create(.file, name: name, parent: parent, assetID: asset)
                        try refresh(selectID: file.id)
                    }
                }
            case .importOutline:
                let target = space
                guard let source = chooseFile("개요 가져오기", outlineOnly: true) else { return }
                guard space === target, canOrganize else { throw AccountError.rejected(403) }
                let name = suggested(source.deletingPathExtension().lastPathComponent, parent: parent)
                try EntryNameEdit.document(entry).validate(name, in: store)
                try importDocument(source, named: name, parent: parent)
            case .attach, .link:
                guard let entry, let asset = entry.assetID else { return }
                if action == .link {
                    try insert(WorkspacePart(type: .link, fileID: entry.id, name: entry.name))
                } else {
                    let id = try current?.privateStore?.privateAttachment(asset, from: store) ?? asset
                    try insert(Self.attachment(id, name: entry.name))
                }
            }
        } catch {
            sidebar.reload(space.explorerEntries, currentID: currentID, selectID: currentID)
            showError(error)
        }
    }

    private func move(_ entry: WorkspaceEntry) throws {
        let target = space
        let entries = target.explorerEntries
        let parents = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.parent) })
        let folders = entries.filter { item in
            guard item.kind == .folder, item.id != entry.parent,
                  entry.isPrivateEntry || !item.isPrivateEntry else { return false }
            var next: String? = item.id
            while let id = next {
                if id == entry.id { return false }
                next = parents[id] ?? nil
            }
            return true
        }
        var options = folders.map(path)
        var ids = folders.map { Optional($0.id) }
        if entry.parent != nil {
            options.insert(displayName + " (최상위)", at: 0)
            ids.insert(nil, at: 0)
        }
        guard !options.isEmpty else { throw WorkspaceIssue("옮길 수 있는 다른 폴더가 없습니다.") }
        guard let selected = choose("‘\(entry.name)’ 이동", options: options, button: "이동") else { return }
        guard space === target else { throw WorkspaceStoreError.invalidEntry }
        try moveEntry(entry, to: ids[selected])
    }

    func importDocument(_ source: URL, named name: String, parent: String?) throws {
        guard canOrganize else { throw AccountError.rejected(403) }
        try WorktreeProfile.checkFile(source)
        let outline = try Outline(data: Data(contentsOf: source))
        let rows = outline.rows.map { WorkspaceRow(row: $0, parts: [.init(type: .text, text: $0.storedText)]) }
        try saveCurrent()
        let added = try space.createExplorerDocument(name: name, parent: parent, rows: rows)
        try openDocument(added.id)
    }

    @objc(saveDocumentAs:) func duplicateDocument(_ sender: Any?) {
        guard canOrganize, let entry = activeEntry else { return }
        editEntryName(.copy(entry))
    }

    @objc func moveBranch(_ sender: Any?) { chooseTarget(copy: false) }
    @objc func copyBranch(_ sender: Any?) { chooseTarget(copy: true) }

    private func chooseTarget(copy: Bool) {
        guard canOrganize, let source = current, let entry = activeEntry else { return }
        let documents = space.explorerEntries.filter {
            $0.kind == .document && $0.id != entry.id && $0.isPrivateEntry == entry.isPrivateEntry
        }
        let verb = copy ? "복사" : "이동"
        do {
            guard !documents.isEmpty else { throw WorkspaceIssue("먼저 대상 문서를 만들어 주세요.") }
            guard let index = choose("현재 행과 하위 행을 다른 문서 끝으로 " + verb,
                                     options: documents.map(path), button: verb) else { return }
            guard current === source else { throw WorkspaceStoreError.invalidEntry }
            try transferBranch(to: documents[index], copy: copy)
        } catch {
            do { try refresh() } catch { showError(error) }
            NSAlert(error: error).runModal()
        }
    }

    func transferBranch(to target: WorkspaceEntry, copy: Bool) throws {
        guard canOrganize else { throw AccountError.rejected(403) }
        guard let current, !current.privateActionPending, current.isPrivateTab == target.isPrivateEntry,
              activeEntry?.isPrivateEntry == target.isPrivateEntry, target.kind == .document,
              try store.explorerEntries().contains(where: {
                  $0.id == target.id && $0.isPrivateEntry == target.isPrivateEntry && $0.kind == .document
                      && $0.parent == target.parent && $0.name == target.name
              }) else { throw WorkspaceStoreError.invalidEntry }
        try saveCurrent()
        guard let source = currentID, let revision = currentRevision, let row = editor?.workspaceRowID else {
            throw WorkspaceIssue("옮길 행을 선택해 주세요.")
        }
        let destination = panes.session(for: target.id, in: space)
        if let destination { try saveExplorerSession(destination) }
        let inserted = try editingStore.transfer(row: row, from: source, revision: revision, to: target.id,
                                                 targetRevision: destination?.revision ?? target.revision,
                                                 copy: copy) { rows in
            // Check the editor's attachment and outline limits before removing the source.
            _ = try WorkspaceContent().load(rows)
        }
        // A transfer edits storage directly without going through an editor callback.
        for owner in paneWindows {
            if !copy { owner.keepPreview(for: source) }
            owner.keepPreview(for: target.id)
        }
        // Never replay pre-transfer undo operations against another document's rows.
        if target.isPrivateEntry {
            space.privateTabUpdates()
            space.privateSync.wake()
            try openDocument(target.id)
        } else {
            if !copy { try openDocument(source, reload: true) }
            try openDocument(target.id, reload: true)
        }
        // Scrolling alone would leave the caret on the destination's first row.
        guard let editor = panes.session(for: target.id, in: space)?.editor, let ids = editor.workspace?.ids,
              let root = editor.lines.last(where: { ids[editor.outline.rows[$0.row].id] == inserted }) else { return }
        let caret = NSRange(location: root.start, length: 0)
        editor.setSelectedRange(caret)
        editor.scrollRangeToVisible(caret)
    }

    private func chooseFile(_ prompt: String, outlineOnly: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        if outlineOnly { panel.allowedContentTypes = [UTType(filenameExtension: "r6") ?? .json] }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func attachment(_ id: String, name: String) -> WorkspacePart {
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
        let kind: WorkspacePart.Kind = type?.conforms(to: .image) == true ? .image
            : type?.conforms(to: .audio) == true ? .audio : .file
        return WorkspacePart(type: kind, assetID: id, name: name)
    }

    @objc func attachFile(_ sender: Any?) {
        guard canEdit, editor != nil, let source = chooseFile("파일 첨부") else { return }
        editor?.finishComposition()
        importAsset(source, into: editingStore) { [self] asset in
            try insert(Self.attachment(asset, name: source.lastPathComponent))
        }
    }

    // Keep the insertion point stable while copying a large file off the main thread.
    private func importAsset(_ source: URL, into target: WorkspaceStore? = nil, apply: @escaping (String) throws -> Void) {
        guard let window, !importing else { return }
        importing = true
        let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 84),
                            styleMask: .titled, backing: .buffered, defer: false)
        let label = NSTextField.r6Label("가져오는 중 · " + source.lastPathComponent)
        label.frame = NSRect(x: 22, y: 43, width: 316, height: 22)
        label.lineBreakMode = .byTruncatingMiddle
        let progress = NSProgressIndicator(frame: NSRect(x: 22, y: 16, width: 316, height: 18))
        sheet.contentView?.addSubview(label)
        sheet.contentView?.addSubview(progress)
        progress.startAnimation(nil)
        window.beginSheet(sheet)
        Task {
            let result: Result<String, Error>
            do { result = .success(try await (target ?? store).importAssetInBackground(source)) }
            catch { result = .failure(error) }
            window.endSheet(sheet)
            guard finishAssetImport() else { return }
            do { try apply(result.get()) } catch { showError(error) }
        }
    }

    func finishAssetImport() -> Bool {
        precondition(importing)
        importing = false
        if let close = onRevokedImport {
            onRevokedImport = nil
            close()
            return false
        }
        return canEdit && window?.isExcludedFromWindowsMenu == false
    }

    private func insert(_ part: WorkspacePart) throws {
        guard let editor else { throw WorkspaceIssue("첨부할 문서를 열어 주세요.") }
        window?.makeFirstResponder(editor)
        try editor.insertPart(part)
    }
}

extension WorkspaceWindow {
    @objc(saveDocument:) func saveWorkspace(_ sender: Any?) {
        guard let session = current, !session.privateActionPending else { return }
        do {
            if session.isPrivateTab, activeEntry == nil {
                guard try !store.isDraftWorkspace else { throw WorkspaceStoreError.invalidEntry }
                return beginPrivateSave()
            }
            try saveSession(session)
            // An autosave can already have flushed the text. Only an explicit save keeps the file on close.
            if session.isPrivateTab, activeEntry?.isDraft == true {
                try keepDraft(session)
            }
        } catch { showError(error) }
    }

    func prepareToClose() -> Bool {
        guard shortcutEditor?.canLeaveWorkspace() != false else { return false }
        guard !importing, !panes.sessions.contains(where: \.privateActionPending) else { return false }
        do {
            try saveForClose()
            return true
        } catch {
            showError(error)
            return false
        }
    }

    var serverSwitchIssue: WorkspaceIssue? {
        editingIssue(then: "서버를 전환하세요.").map(WorkspaceIssue.init)
    }

    func editingIssue(then action: String) -> String? {
        if importing || window?.attachedSheet != nil || panes.sessions.contains(where: \.privateActionPending) {
            return "가져오기나 편집 작업을 마친 뒤 다시 시도하세요."
        }
        if sidebar.editing != nil || panel.organizations.draft != nil {
            return "‘\(displayName)’에서 탐색기나 조직의 입력을 확정하거나 취소한 뒤 \(action)"
        }
        if panes.contents.values.contains(where: { $0.editor.inlinePanel != nil }) {
            return "‘\(displayName)’에서 페이지 제목이나 첨부 설정 입력을 확정하거나 취소한 뒤 \(action)"
        }
        if commentUI.hasDrafts {
            return "‘\(displayName)’에서 작성 중인 댓글을 보내거나 초안을 지운 뒤 \(action)"
        }
        return nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { prepareToClose() }

    func windowWillClose(_ notification: Notification) {
        commandPalette?.dismiss()
        shortcutEditor?.dismiss()
        commandChord.cancel()
        editor?.cancelImagePaste()
        // Programmatic close can bypass windowShouldClose.
        // The last tab can move while its autosave is still in flight.
        if !paneLayout.tabs.isEmpty {
            do { try saveForClose() }
            catch { NSLog("창 닫기 중 저장 실패: %@", error.localizedDescription) }
        }
        stopFinding()
        previews.cancelAll()
        panel.organizations.clear()
        panel.settings.dismissPopover()
        collaboration.disconnect()
        _ = leavePaneWindows()
        reconcileSpaces(closing: true)
        onClose?()
    }
}
