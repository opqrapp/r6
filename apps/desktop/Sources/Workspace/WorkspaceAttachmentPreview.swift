import AppKit
import ImageIO
import Quartz
import UniformTypeIdentifiers

extension WorkspaceWindow {
    func attachmentURL(_ part: WorkspacePart) throws -> URL {
        if let fileID = part.fileID {
            if try WorkspaceStore.hasDocumentScope(store.db) {
                throw WorkspaceIssue("이 링크의 원본은 공유 범위에 포함되지 않습니다. 소유자에게 파일 첨부를 요청하세요.")
            }
            guard let id = try store.entries().first(where: { $0.id == fileID })?.assetID else {
                throw WorkspaceStoreError.missingAsset
            }
            return try store.assetURL(id)
        }
        guard let id = part.assetID else { throw WorkspaceStoreError.missingAsset }
        return try editingStore.assetURL(id)
    }

    static func attachmentFilename(_ label: String?, mime: String) -> String {
        WorkspaceStore.attachmentFilename(label, mime: mime)
    }

    func saveAttachmentCopy(_ source: URL, to target: URL) throws {
        try store.saveAttachmentCopy(source, to: target)
    }

    func copyImage(_ part: WorkspacePart, to board: NSPasteboard) throws {
        guard part.type == .image else { throw WorkspaceStoreError.missingAsset }
        let source = try attachmentURL(part)
        guard let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= SyncAsset.maxSize else { throw WorkspaceIssue("128 MiB가 넘는 이미지는 사본으로 저장해 주세요.") }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        // The display name is editable and the stored file has no extension.
        guard data.count == size, let image = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(image) as String?,
              UTType(identifier)?.conforms(to: .image) == true else {
            throw WorkspaceIssue("이미지를 읽을 수 없습니다.")
        }
        board.clearContents()
        guard board.setData(data, forType: .init(identifier)) else {
            throw WorkspaceIssue("이미지를 클립보드에 복사할 수 없습니다.")
        }
    }

    func exportAttachment(_ part: WorkspacePart, isCurrent: () -> Bool) throws {
        let source = try attachmentURL(part)
        let mime = try (part.fileID == nil ? editingStore : store).assetFormat(source.lastPathComponent)
        let save = NSSavePanel()
        save.nameFieldStringValue = Self.attachmentFilename(part.name, mime: mime)
        guard save.runModal() == .OK, let url = save.url else { return }
        guard isCurrent(), try attachmentURL(part) == source else {
            throw WorkspaceIssue("원래 첨부가 바뀌었습니다. 다시 선택해 주세요.")
        }
        try saveAttachmentCopy(source, to: url)
    }

    func openAttachment(_ part: WorkspacePart) {
        do {
            let original = try attachmentURL(part)
            let sourceStore = store
            // Quick Look needs a filename extension. Keep external tools away from the shared original.
            let files = FileManager.default
            let root = try WorktreeProfile.applicationDirectory()
            let directory = root.appending(component: ".preview-" + UUID().uuidString, directoryHint: .isDirectory)
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            let mime = try (part.fileID == nil ? editingStore : store).assetFormat(original.lastPathComponent)
            let name = Self.attachmentFilename(part.name, mime: mime)
            let temp = directory.appendingPathComponent(name)
            try files.copyItem(at: original, to: temp)
            let preview = NSAlert()
            preview.messageText = part.name ?? name
            var frame = NSRect(x: 0, y: 0, width: 550, height: 390)
            if part.type == .image, let screen = window?.screen?.visibleFrame {
                frame.size = NSSize(width: min(1080, screen.width * 0.8), height: min(960, screen.height * 0.7))
            }
            if let view = QLPreviewView(frame: frame, style: .normal) {
                view.previewItem = temp as NSURL
                preview.accessoryView = view
            }
            let close = preview.addButton(withTitle: "닫기")
            if part.type == .image { close.keyEquivalent = "\u{1b}" }
            preview.addButton(withTitle: "사본 저장…")
            if preview.runModal() == .alertSecondButtonReturn {
                guard store === sourceStore, try attachmentURL(part) == original else {
                    throw WorkspaceIssue("원래 첨부가 바뀌었습니다. 다시 선택해 주세요.")
                }
                try exportAttachment(part) { store === sourceStore }
            }
        } catch { showError(error) }
    }
}
