import AppKit

extension OutlineEditor {
    private enum ImageAction { case open, copy, save, width, automatic, settings }

    private struct ImageChoice {
        let action: ImageAction
        let part: WorkspacePart
        let tree: Outline
        let row: Row
        let start: Int
    }

    private var imageOwner: WorkspaceWindow? {
        guard let window, let owner = window.windowController as? WorkspaceWindow,
              !window.isExcludedFromWindowsMenu, !owner.panes.switching, owner.editor === self,
              owner.editingStore.id == workspaceID, let session = documentSession, owner.current === session,
              session.isPrivateTab || owner.paneEntries[session.id]?.kind == .document else { return nil }
        return owner
    }

    func currentImage(at index: Int, part: WorkspacePart) -> Bool {
        guard part.type == .image, canFollow, let storage = textStorage,
              workspace?.part(in: storage, at: index) == part else { return false }
        guard let window else { return false }
        return window.windowController is WorkspaceWindow ? imageOwner != nil : documentSession == nil
    }

    var canChangeImage: Bool {
        guard canEditVisibleRows, !isPreparingImagePaste, inlinePanel == nil, let window else { return false }
        return window.windowController is WorkspaceWindow ? imageOwner?.canEdit == true : documentSession == nil
    }

    var canEditSelectedImage: Bool { selectedImageIndex != nil && canChangeImage }

    @objc func editSelectedImage(_ sender: Any?) {
        guard canChangeImage, let index = selectedImageIndex, let storage = textStorage,
              let part = workspace?.part(in: storage, at: index), currentImage(at: index, part: part) else { return }
        AttachmentDisplayEditor(part: part).present(in: self, at: index)
    }

    func editImageCaption(at index: Int, part: WorkspacePart) {
        guard canChangeImage, currentImage(at: index, part: part) else { return }
        let form = AttachmentDisplayEditor(part: part)
        form.present(in: self, at: index, focusing: form.caption)
    }

    func openImage(at index: Int, part: WorkspacePart) {
        guard currentImage(at: index, part: part) else { return }
        onOpenPart?(part)
    }

    func imageMenu(at index: Int, part: WorkspacePart) -> NSMenu {
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        guard currentImage(at: index, part: part) else { return menu }
        let line = lines[line(at: index)]
        let row = outline.rows[line.row]
        let available = (try? imageOwner?.attachmentURL(part)) != nil
        func add(_ title: String, _ action: ImageAction, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: #selector(chooseImageAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.representedObject = ImageChoice(action: action, part: part, tree: outline, row: row, start: line.start)
            item.isEnabled = enabled
            if action == .automatic && part.width == nil { item.state = .on }
        }
        add("첨부 열기", .open, enabled: onOpenPart != nil)
        add("이미지 복사", .copy, enabled: available)
        add("사본 저장…", .save, enabled: available)
        if canChangeImage {
            menu.addItem(.separator())
            add("너비 조절…", .width)
            add("자동 너비", .automatic)
            add("표시 설정…", .settings)
        }
        return menu
    }

    @objc private func chooseImageAction(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ImageChoice else { return }
        let index = sender.tag
        let part = choice.part
        // The same asset can occur more than once, even at the same offset after folding.
        func matches() -> Bool {
            guard choice.tree === outline, currentImage(at: index, part: part) else { return false }
            let line = lines[line(at: index)]
            let row = outline.rows[line.row]
            return line.start == choice.start && row.id == choice.row.id && row.text.utf8.elementsEqual(choice.row.text.utf8)
        }
        guard matches() else { return }
        do {
            switch choice.action {
            case .open:
                openImage(at: index, part: part)
            case .copy:
                try imageOwner?.copyImage(part, to: editingPasteboard)
            case .save:
                try imageOwner?.exportAttachment(part, isCurrent: matches)
            case .width, .settings:
                guard canChangeImage else { return }
                let form = AttachmentDisplayEditor(part: part)
                form.present(in: self, at: index, focusing: choice.action == .width ? form.width : form.name)
            case .automatic:
                guard canChangeImage, part.width != nil else { return }
                var updated = part
                updated.width = nil
                try updateImage(at: index, original: part, updated: updated)
            }
        } catch {
            warn(error.localizedDescription)
        }
    }
}
