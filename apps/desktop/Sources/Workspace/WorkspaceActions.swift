import AppKit
import Quartz
import UniformTypeIdentifiers

extension WorkspaceWindow {
    private func suggested(_ base: String, parent: String?) -> String {
        let existing = Set(entries.filter { $0.parent == parent }.map(\.name))
        if !existing.contains(base) { return base }
        var index = 2
        while existing.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    private func askName(_ title: String, initial: String, button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.stringValue = initial
        input.setAccessibilityLabel("이름")
        alert.accessoryView = input
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = input
        input.selectText(nil)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func choose(_ title: String, options: [String], button: String) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 310, height: 28))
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
        guard sidebar.selectedSpace == nil,
              panel.organizationID == nil || panel.organizationID == panel.activeOrganizationID else {
            showError(WorkspaceIssue("항목을 추가할 워크스페이스의 문서를 먼저 열어 주세요."))
            return
        }
        performAction(action, sidebar.selection)
    }

    func performAction(_ action: WorkspaceAction, _ entry: WorkspaceEntry?) {
        let parent = entry?.kind == .folder ? entry?.id : entry?.parent
        do {
            switch action {
            case .newDocument, .newFolder:
                let folder = action == .newFolder
                let initial = suggested(folder ? "새 폴더" : "제목 없음", parent: parent)
                guard let name = askName(folder ? "새 폴더" : "새 문서", initial: initial, button: "만들기") else { return }
                try saveCurrent()
                let added = try store.create(folder ? .folder : .document, name: name, parent: parent)
                if folder { try refresh(selectID: added.id) }
                else { try openDocument(added.id) }
            case .open:
                if let entry, entry.kind == .document { try openDocument(entry.id) }
                else if let entry { openAttachment(.init(type: .link, fileID: entry.id, name: entry.name)) }
            case .rename:
                guard let entry, let name = askName("이름 변경", initial: entry.name, button: "변경") else { return }
                try store.update(entry.id, name: name, parent: entry.parent)
                try refresh(selectID: entry.id)
            case .move:
                if let entry { try move(entry) }
            case .addFile, .replaceFile:
                guard let source = chooseFile(action == .addFile ? "파일 추가" : "파일 교체") else { return }
                try saveCurrent()
                importAsset(source) { [self] asset in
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
                guard let source = chooseFile("개요 가져오기", outlineOnly: true) else { return }
                let name = suggested(source.deletingPathExtension().lastPathComponent, parent: parent)
                try importDocument(source, named: name, parent: parent)
            case .attach, .link:
                guard let entry, let asset = entry.assetID else { return }
                let part = action == .link ? WorkspacePart(type: .link, fileID: entry.id, name: entry.name)
                    : Self.attachment(asset, name: entry.name)
                try insert(part)
            }
        } catch {
            sidebar.reload(entries, currentID: currentID, selectID: currentID)
            showError(error)
        }
    }

    private func move(_ entry: WorkspaceEntry) throws {
        let parents = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.parent) })
        let folders = entries.filter { item in
            guard item.kind == .folder, item.id != entry.parent else { return false }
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
        try store.update(entry.id, name: entry.name, parent: ids[selected])
        try refresh(selectID: entry.id)
    }

    func importDocument(_ source: URL, named name: String, parent: String?) throws {
        let outline = try Outline(data: Data(contentsOf: source))
        let rows = outline.rows.map { WorkspaceRow(depth: $0.depth, content: [.init(type: .text, text: $0.text)]) }
        try saveCurrent()
        let added = try store.create(.document, name: name, parent: parent, rows: rows)
        try openDocument(added.id)
    }

    @objc(saveDocumentAs:) func duplicateDocument(_ sender: Any?) {
        guard let entry = activeEntry,
              let name = askName("현재 문서의 사본 저장", initial: suggested(entry.name + " 사본", parent: entry.parent),
                                 button: "저장") else { return }
        do {
            try saveCurrent()
            try saveCopy(named: name)
        } catch { showError(error) }
    }

    @objc func moveBranch(_ sender: Any?) { chooseTarget(copy: false) }
    @objc func copyBranch(_ sender: Any?) { chooseTarget(copy: true) }

    private func chooseTarget(copy: Bool) {
        let documents = entries.filter { $0.kind == .document && $0.id != currentID }
        let verb = copy ? "복사" : "이동"
        do {
            guard !documents.isEmpty else { throw WorkspaceIssue("먼저 대상 문서를 만들어 주세요.") }
            guard let index = choose("현재 행과 하위 행을 다른 문서 끝으로 " + verb,
                                     options: documents.map(path), button: verb) else { return }
            try transferBranch(to: documents[index], copy: copy)
        } catch {
            do { try refresh() } catch { showError(error) }
            NSAlert(error: error).runModal()
        }
    }

    func transferBranch(to target: WorkspaceEntry, copy: Bool) throws {
        try saveCurrent()
        guard let source = activeEntry, let row = editor?.workspaceRowID else {
            throw WorkspaceIssue("옮길 행을 선택해 주세요.")
        }
        try store.transfer(row: row, from: source.id, revision: source.revision,
                           to: target.id, targetRevision: target.revision, copy: copy) { rows in
            // Check the editor's attachment and outline limits before removing the source.
            _ = try WorkspaceContent().load(rows)
        }
        // Never replay pre-transfer undo operations against another document's rows.
        if !copy { try openDocument(source.id, reload: true) }
        try openDocument(target.id, reload: true)
        editor?.scrollToEndOfDocument(nil)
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
        guard editor != nil, let source = chooseFile("파일 첨부") else { return }
        editor?.finishComposition()
        importAsset(source) { [self] asset in
            try insert(Self.attachment(asset, name: source.lastPathComponent))
        }
    }

    // Keep the insertion point stable while copying a large file off the main thread.
    private func importAsset(_ source: URL, apply: @escaping (String) throws -> Void) {
        guard let window, !importing else { return }
        importing = true
        let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 84),
                            styleMask: .titled, backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: "가져오는 중 · " + source.lastPathComponent)
        label.frame = NSRect(x: 22, y: 43, width: 316, height: 22)
        label.lineBreakMode = .byTruncatingMiddle
        let progress = NSProgressIndicator(frame: NSRect(x: 22, y: 16, width: 316, height: 18))
        sheet.contentView?.addSubview(label)
        sheet.contentView?.addSubview(progress)
        progress.startAnimation(nil)
        window.beginSheet(sheet)
        Task {
            let result: Result<String, Error>
            do { result = .success(try await store.importAssetInBackground(source)) }
            catch { result = .failure(error) }
            window.endSheet(sheet)
            importing = false
            do { try apply(result.get()) } catch { showError(error) }
        }
    }

    private func insert(_ part: WorkspacePart) throws {
        guard let editor else { throw WorkspaceIssue("첨부할 문서를 열어 주세요.") }
        window?.makeFirstResponder(editor)
        try editor.insertPart(part)
    }

    func attachmentURL(_ part: WorkspacePart) throws -> URL {
        if let fileID = part.fileID {
            guard let id = try store.entries().first(where: { $0.id == fileID })?.assetID else {
                throw WorkspaceStoreError.missingAsset
            }
            return try store.assetURL(id)
        }
        guard let id = part.assetID else { throw WorkspaceStoreError.missingAsset }
        return try store.assetURL(id)
    }

    func openAttachment(_ part: WorkspacePart) {
        do {
            let original = try attachmentURL(part)
            // Quick Look needs a filename extension. Keep external tools away from the shared original.
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: directory) }
            let name = ((part.name ?? "첨부 파일") as NSString).lastPathComponent
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw WorkspaceStoreError.corrupt }
            var temp = directory.appendingPathComponent(name)
            let mime = try store.assetFormat(original.lastPathComponent)
            if let type = UTType(mimeType: mime), let ext = type.preferredFilenameExtension,
               UTType(filenameExtension: temp.pathExtension) != type {
                temp.appendPathExtension(ext)
            }
            try files.copyItem(at: original, to: temp)
            let preview = NSAlert()
            preview.messageText = name
            if let view = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 550, height: 390), style: .normal) {
                view.previewItem = temp as NSURL
                preview.accessoryView = view
            }
            preview.addButton(withTitle: "닫기")
            preview.addButton(withTitle: "사본 저장…")
            if preview.runModal() == .alertSecondButtonReturn {
                let save = NSSavePanel()
                save.nameFieldStringValue = name
                if save.runModal() == .OK, let url = save.url {
                    try files.copyItem(at: original, to: url)
                }
            }
        } catch { showError(error) }
    }
}
