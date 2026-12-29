import AppKit
import UniformTypeIdentifiers

extension OutlineEditor {
    private static let preparingImage = "이미지 준비 중 · Esc로 취소"

    var isPreparingImagePaste: Bool { imagePasteTask != nil }
    var canPasteImage: Bool { !isPreparingImagePaste && imagePasteOwner != nil }

    // The active pane can move to a different document or workspace during the import.
    private var imagePasteOwner: WorkspaceWindow? {
        guard canEditVisibleRows, workspace != nil, isOutlineMode || selectedRanges.count == 1,
              let window, window.firstResponder === self, window.attachedSheet == nil,
              !window.isExcludedFromWindowsMenu, let owner = window.windowController as? WorkspaceWindow,
              owner.canEdit, !owner.importing, !owner.panes.switching, owner.editor === self,
              let session = documentSession, owner.current === session, owner.editingStore.id == workspaceID,
              session.isPrivateTab || owner.paneEntries[session.id]?.kind == .document else { return nil }
        return owner
    }

    func startImagePaste(_ data: Data, type: UTType) {
        guard !isPreparingImagePaste, canFollow, let owner = imagePasteOwner else { return }
        if isOutlineMode {
            guard outline.rows[lines[selectedLines.lowerBound].row].id != focusID else {
                warnMoveOutsideFocus()
                return
            }
        } else {
            guard let storage = textStorage, validSelection([selectedRange()], in: storage.mutableString),
                  !protect(selectedRange()) else { return }
        }

        dismissInputCommands()
        let store = owner.editingStore
        let ranges = selectedRanges
        let mode = isOutlineMode
        let target = { @MainActor [weak self, weak owner, weak documentSession] in
            guard let self, let documentSession, self.documentSession === documentSession,
                  let owner, self.imagePasteOwner === owner, owner.editingStore === store,
                  self.canFollow, self.isOutlineMode == mode,
                  self.selectedRanges == ranges else { return false }
            return true
        }
        window?.subtitle = Self.preparingImage
        imagePasteTask = Task { [weak self, lease = owner.lease] in
            // Closing the last pane can release the package while a cancelled write is finishing.
            defer { withExtendedLifetime(lease) {} }
            do {
                try Task.checkCancellation()
                let part = try await store.importClipboardImage(data, type: type, canPublish: target)
                guard !Task.isCancelled, let self else { return }
                guard target() else { throw CancellationError() }
                // Inserting the attachment changes the selection and the tree itself.
                self.finishImagePaste()
                try self.insertPart(part)
            } catch {
                // A cancelled worker can finish after the user has started a new paste.
                guard !Task.isCancelled, let self else { return }
                self.finishImagePaste()
                self.warn(error is CancellationError
                    ? "편집 위치나 권한이 바뀌어 이미지 붙여넣기를 취소했습니다."
                    : error.localizedDescription)
            }
        }
    }

    @discardableResult
    func cancelImagePaste(_ reason: String? = nil) -> Bool {
        guard let task = imagePasteTask else { return false }
        task.cancel()
        finishImagePaste()
        if let reason { warn(reason) }
        return true
    }

    private func finishImagePaste() {
        imagePasteTask = nil
        if window?.subtitle == Self.preparingImage { window?.subtitle = "" }
    }
}
