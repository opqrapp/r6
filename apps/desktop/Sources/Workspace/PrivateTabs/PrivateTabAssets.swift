import Foundation

extension WorkspaceStore {
    func privateAttachment(_ id: String, from source: WorkspaceStore) throws -> String {
        guard try isPrivateRepository else { throw WorkspaceStoreError.invalidEntry }
        var installed = [URL]()
        do {
            return try db.transaction { try copyTabAsset(id, from: source, installed: &installed) }
        } catch {
            for file in installed { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    func copyTabAsset(_ key: String, from source: WorkspaceStore, installed: inout [URL]) throws -> String {
        let asset = try source.db.one("SELECT hash,size,format FROM assets WHERE id=?", [key]) {
            try SyncAsset(hash: $0.string(0), size: $0.number(1), format: $0.string(2))
        }
        let copy = url.appending(component: ".asset-" + UUID().uuidString)
        try FileManager.default.copyItem(at: source.assetURL(key), to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        guard try Self.verifiedPrivateAsset(copy, matches: asset) else { throw WorkspaceStoreError.missingAsset }
        let ids = try installSyncAssets([asset], files: [asset.hash: copy], installed: &installed)
        guard let id = ids[asset.hash] else { throw WorkspaceStoreError.missingAsset }
        return id
    }

    // Open editors may still need unreferenced assets for undo. Clean up after the last tab.
    func clearUnusedPrivateAssets() throws {
        guard try isPrivateRepository else { throw WorkspaceStoreError.invalidEntry }
        let files: [URL] = try db.transaction {
            guard try db.one("SELECT count(*) FROM entries", [], { try $0.number(0) }) == 0 else { return [] }
            let ids = try db.query("SELECT id FROM assets") { try $0.string(0) }
            let urls = try ids.map { try assetPath($0) }
            try db.run("DELETE FROM assets", [])
            return urls
        }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }
}
