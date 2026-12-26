import AppKit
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
        return try store.assetURL(id)
    }

    // Display labels may contain slashes or exceed the filesystem component limit.
    static func attachmentFilename(_ label: String?, mime: String) -> String {
        let type = UTType(mimeType: mime)
        let ext = type?.preferredFilenameExtension
        var name = label ?? ""
        if let ext, UTType(filenameExtension: (name as NSString).pathExtension) != type {
            name += "." + ext
        }
        if let label, !label.isEmpty, label != ".", label != "..",
           !label.unicodeScalars.contains("/"), !label.contains("\0"), name.fitsLocalFilename {
            return name
        }
        return "첨부 파일" + (ext.map { "." + $0 } ?? "")
    }

    // The save panel already confirmed replacement. Stage the full copy first
    // so a failed export leaves the existing file readable.
    func saveAttachmentCopy(_ source: URL, to target: URL) throws {
        let inPlace = try OutlineFiles.editsInPlace(target)
        let files = FileManager.default
        guard files.fileExists(atPath: target.path) else {
            return try files.copyItem(at: source, to: target)
        }
        var relation = FileManager.URLRelationship.other
        try files.getRelationship(&relation, ofDirectoryAt: store.url, toItemAt: target)
        guard relation == .other, inPlace || target.pathExtension.lowercased() != "r6",
              try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw WorkspaceIssue("다른 파일이나 위치를 선택해 주세요.")
        }
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: target, create: true)
        defer { try? files.removeItem(at: directory) }
        let temporary = directory.appendingPathComponent("copy")
        try files.copyItem(at: source, to: temporary)
        _ = try files.replaceItemAt(target, withItemAt: temporary)
    }

    func openAttachment(_ part: WorkspacePart) {
        do {
            let original = try attachmentURL(part)
            // Quick Look needs a filename extension. Keep external tools away from the shared original.
            let files = FileManager.default
            let root = try WorktreeProfile.applicationDirectory()
            let directory = root.appending(component: ".preview-" + UUID().uuidString, directoryHint: .isDirectory)
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            let mime = try store.assetFormat(original.lastPathComponent)
            let name = Self.attachmentFilename(part.name, mime: mime)
            let temp = directory.appendingPathComponent(name)
            try files.copyItem(at: original, to: temp)
            let preview = NSAlert()
            preview.messageText = part.name ?? name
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
                    try saveAttachmentCopy(original, to: url)
                }
            }
        } catch { showError(error) }
    }
}
