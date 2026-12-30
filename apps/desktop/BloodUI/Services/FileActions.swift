import Foundation

// Retained by the open panel. A workspace switch or a replaced target must
// invalidate the choice, even when the destination was the root directory.
@MainActor
private final class FileChoice {
    let tabs: TabStore
    let id: UInt64
    let entry: WorkspaceEntry?

    init(_ id: UInt64, in service: DesktopService) throws {
        tabs = service.tabs
        self.id = id
        entry = id == 0 ? nil : try service.entry(id)
    }
}

@MainActor
@_cdecl("dp_file_choice")
func desktopFileChoice(_ id: UInt64) -> UnsafeMutableRawPointer? {
    guard let choice = try? FileChoice(id, in: .shared) else { return nil }
    return Unmanaged.passRetained(choice).toOpaque()
}

@MainActor
@_cdecl("dp_check_file_choice")
func desktopCheckChoice(_ object: UnsafeRawPointer) -> Bool {
    let choice = Unmanaged<FileChoice>.fromOpaque(object).takeUnretainedValue()
    let service = DesktopService.shared
    if service.tabs !== choice.tabs { return false }
    guard let entry = choice.entry else { return choice.id == 0 }
    return (try? service.entry(choice.id)) == entry
}

extension DesktopService {
    func replaceFile(_ id: UInt64, path: String) throws -> Data {
        let store = try requireStore(organize: true)
        let source = try entry(id)
        guard source.kind == .file, path.hasPrefix("/"), !path.utf8.contains(0) else {
            throw WorkspaceStoreError.invalidEntry
        }
        let asset = try store.importAsset(URL(fileURLWithPath: path))
        guard try entry(id) == source else { throw WorkspaceStoreError.conflict }
        try store.replaceFile(source.id, assetID: asset)
        return try catalog()
    }

    func explorerToken(_ id: UInt64, file: UInt64, link: Bool) throws -> Data {
        let item = try entry(id)
        let store = try documentStore(item, write: true)
        let main = try requireStore()
        let origin = try entry(file)
        guard origin.kind == .file, let asset = origin.assetID,
              let doc = documents[item.id], doc.revision == item.revision else {
            throw WorkspaceStoreError.conflict
        }
        let part: WorkspacePart
        if link {
            guard try !WorkspaceStore.hasDocumentScope(main.db) else { throw WorkspaceStoreError.invalidEntry }
            part = WorkspacePart(type: .link, fileID: origin.id, name: origin.name)
        } else {
            let value = try item.isPrivateEntry ? store.privateAttachment(asset, from: main) : asset
            part = try attachmentPart(asset: value, name: origin.name, in: store)
        }
        return try Data(doc.content.encode([part]).utf8)
    }
}
