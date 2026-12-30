import Foundation

struct AttachmentOrigin {
    let item: WorkspaceEntry
    let asset: String
    let session: UInt64
    let scalar: UInt32
}

extension DesktopService {
    private func resolve(_ part: WorkspacePart, in store: WorkspaceStore) throws -> (WorkspaceStore, String) {
        if part.type == .link {
            let main = try requireStore()
            guard let file = part.fileID, try !WorkspaceStore.hasDocumentScope(main.db),
                  let id = try main.entries().first(where: { $0.id == file && $0.kind == .file })?.assetID else {
                throw WorkspaceIssue("원본이 공유되지 않았거나 다른 파일로 바뀌었습니다.")
            }
            return (main, id)
        }
        guard let asset = part.assetID else { throw WorkspaceStoreError.missingAsset }
        return (store, asset)
    }

    func previewPart(_ part: WorkspacePart, source: WorkspaceEntry, document: DesktopDocument,
                     scalar: UInt32, store: WorkspaceStore) throws -> Data {
        let (owner, asset) = try resolve(part, in: store)
        if document.session == 0 { document.session = issueID() }
        let origin = AttachmentOrigin(item: source, asset: asset, session: document.session, scalar: scalar)
        return try preview(origin, name: part.name, store: owner)
    }

    func preview(_ origin: AttachmentOrigin, name label: String?, store: WorkspaceStore) throws -> Data {
        guard tabs.previews.count < 64 else { throw WorkspaceIssue("다른 미리보기를 닫고 다시 시도하세요.") }
        let original = try store.assetURL(origin.asset)
        let name = WorkspaceStore.attachmentFilename(label, mime: try store.assetFormat(origin.asset))
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let target = folder.appending(component: name)
        do {
            try FileManager.default.copyItem(at: original, to: target)
            tabs.previews[target.path] = origin
            return Data(target.path.utf8)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // Never export bytes from the viewer's temporary copy. Recheck both
    // the document revision and the actual linked asset after the save panel.
    func exportPreview(_ file: URL, to target: URL) throws {
        let store = try requireStore()
        guard let origin = tabs.previews[file.path], try store.explorerEntries().contains(origin.item) else {
            throw WorkspaceIssue("원래 첨부가 바뀌었습니다. 다시 선택해 주세요.")
        }
        let source: WorkspaceStore
        if origin.item.kind == .document {
            guard let doc = documents[origin.item.id], doc.session == origin.session,
                  doc.revision == origin.item.revision, let symbol = Unicode.Scalar(origin.scalar),
                  let part = doc.content.parts(in: String(symbol)).first else {
                throw WorkspaceStoreError.conflict
            }
            let (owner, asset) = try resolve(part, in: documentStore(origin.item))
            guard asset == origin.asset else { throw WorkspaceStoreError.conflict }
            source = owner
        } else {
            guard origin.item.assetID == origin.asset else { throw WorkspaceStoreError.conflict }
            source = store
        }
        try store.saveAttachmentCopy(source.assetURL(origin.asset), to: target)
    }

    func releasePreview(_ file: URL) {
        for context in [tabs] + background.values.map(\.tabs) {
            if let (key, _) = context.previews.first(where: { $0.key == file.path }) {
                context.previews.removeValue(forKey: key)
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: key).deletingLastPathComponent())
                return
            }
        }
    }
}

@MainActor
@_cdecl("dp_finish_preview")
func desktopFinishPreview(_ object: UnsafeRawPointer, _ destination: UnsafeRawPointer?) -> UnsafeMutableRawPointer? {
    let service = DesktopService.shared
    let file = Unmanaged<NSURL>.fromOpaque(object).takeUnretainedValue() as URL
    defer { service.releasePreview(file) }
    guard let destination else { return nil }
    let target = Unmanaged<NSURL>.fromOpaque(destination).takeUnretainedValue() as URL
    do { try service.exportPreview(file, to: target); return nil }
    catch { return Unmanaged.passRetained(error as NSError).toOpaque() }
}
