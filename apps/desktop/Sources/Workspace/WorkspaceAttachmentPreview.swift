import AppKit
import Quartz
import UniformTypeIdentifiers

extension WorkspaceWindow {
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
