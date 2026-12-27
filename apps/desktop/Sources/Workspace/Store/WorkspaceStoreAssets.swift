import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

extension WorkspaceStore {
    private func assetPath(_ id: String) throws -> URL {
        let directory = url.appendingPathComponent("assets", isDirectory: true)
        guard UUID(uuidString: id)?.uuidString == id, try Self.isDirectory(url),
              try Self.isDirectory(directory) else { throw WorkspaceStoreError.missingAsset }
        return directory.appendingPathComponent(id)
    }

    func assetFormat(_ id: String) throws -> String {
        try db.one("SELECT format FROM assets WHERE id=?", [id]) { try $0.string(0) }
    }

    func assetURL(_ id: String) throws -> URL {
        let location = try assetPath(id)
        let (path, size) = try db.one("SELECT path,size FROM assets WHERE id=?", [id]) {
            try ($0.string(0), $0.number(1))
        }
        // Never use a database path to decide which file the app may open.
        guard path == "assets/\(id)",
              let attributes = try? FileManager.default.attributesOfItem(atPath: location.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.referenceCount] as? NSNumber)?.intValue == 1,
              (attributes[.size] as? NSNumber)?.int64Value == size else { throw WorkspaceStoreError.missingAsset }
        return location
    }

    private nonisolated static func digest(_ source: URL, copyingTo target: FileHandle? = nil) throws -> (size: Int64, hash: String) {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var hasher = SHA256()
        var size: Int64 = 0
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            let (next, overflow) = size.addingReportingOverflow(Int64(chunk.count))
            guard !overflow else { throw WorkspaceStoreError.missingAsset }
            try target?.write(contentsOf: chunk)
            hasher.update(data: chunk)
            size = next
        }
        return (size, hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private struct PreparedAsset: Sendable {
        let id: String
        let url: URL
        let mime: String
        let size: Int64
        let hash: String
    }

    private nonisolated static func prepare(_ source: URL, id: String, location: URL) throws -> PreparedAsset {
        try WorktreeProfile.checkFile(source)
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw WorkspaceStoreError.missingAsset }
        let fd = open(location.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            // Publish the reference only after the complete, immutable copy is readable.
            let copied = try digest(source, copyingTo: output)
            try output.synchronize()
            try output.close()
            guard (attributes[.size] as? NSNumber)?.int64Value == copied.size,
                  try digest(location) == copied else { throw WorkspaceStoreError.missingAsset }
            let mime = UTType(filenameExtension: source.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return PreparedAsset(id: id, url: location, mime: mime, size: copied.size, hash: copied.hash)
        } catch {
            try? FileManager.default.removeItem(at: location)
            throw error
        }
    }

    private func publish(_ copy: PreparedAsset) throws -> String {
        var retained = false
        defer {
            if !retained { try? FileManager.default.removeItem(at: copy.url) }
        }
        let stored = try db.transaction {
            try db.run("INSERT INTO assets(id,path,format,size,hash) VALUES(?,?,?,?,?) ON CONFLICT(hash) DO NOTHING",
                       [copy.id, "assets/\(copy.id)", copy.mime, String(copy.size), copy.hash])
            let id = try db.one("SELECT id FROM assets WHERE hash=?", [copy.hash]) { try $0.string(0) }
            _ = try assetURL(id)
            return id
        }
        retained = stored == copy.id
        return stored
    }

    func importAsset(_ source: URL) throws -> String {
        let id = UUID().uuidString
        let copy = try Self.prepare(source, id: id, location: assetPath(id))
        let stored = try publish(copy)
        if stored != id, try Self.digest(assetURL(stored)).hash != copy.hash { throw WorkspaceStoreError.missingAsset }
        return stored
    }

    @MainActor func importAssetInBackground(_ source: URL) async throws -> String {
        let id = UUID().uuidString
        let location = try assetPath(id)
        // Keep the store and its SQLite connection out of both file workers.
        let preparation = Task.detached(priority: .userInitiated) { @Sendable in
            try WorkspaceStore.prepare(source, id: id, location: location)
        }
        let copy = try await preparation.value
        let stored = try publish(copy)
        if stored != id {
            let original = try assetURL(stored)
            let verification = Task.detached(priority: .userInitiated) { @Sendable in
                try WorkspaceStore.digest(original).hash
            }
            guard try await verification.value == copy.hash else { throw WorkspaceStoreError.missingAsset }
        }
        return stored
    }
}

extension WorkspaceStore {
    private func syncAssetID(_ asset: SyncAsset) throws -> String? {
        try asset.validate()
        return try db.query("SELECT id,size FROM assets WHERE hash=?", [asset.hash]) {
            guard try $0.number(1) == asset.size else { throw WorkspaceStoreError.missingAsset }
            return try $0.string(0)
        }.first
    }

    func syncAssetURL(_ asset: SyncAsset) throws -> URL? {
        try syncAssetID(asset).map(assetURL)
    }

    // The worker verified the digest off the main thread. Never derive a local
    // path or UUID from a remote filename, hash or replica-specific identifier.
    func installSyncAssets(_ assets: [SyncAsset], files: [String: URL],
                           installed: inout [URL]) throws -> [String: String] {
        var ids: [String: String] = [:]
        for asset in assets {
            if let existing = try syncAssetID(asset) {
                _ = try assetURL(existing)
                ids[asset.hash] = existing
                continue
            }
            guard let source = files[asset.hash], source.isFileURL else { throw WorkspaceStoreError.missingAsset }
            let manager = FileManager.default
            let attributes = try manager.attributesOfItem(atPath: source.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? NSNumber)?.int64Value == asset.size else {
                throw WorkspaceStoreError.missingAsset
            }
            let id = UUID().uuidString
            let target = try assetPath(id)
            try manager.moveItem(at: source, to: target)
            installed.append(target)
            let file = try FileHandle(forWritingTo: target)
            try file.synchronize()
            try file.close()
            try db.run("INSERT INTO assets(id,path,format,size,hash) VALUES(?,?,?,?,?)",
                       [id, "assets/\(id)", asset.format, String(asset.size), asset.hash])
            _ = try assetURL(id)
            ids[asset.hash] = id
        }
        return ids
    }
}
