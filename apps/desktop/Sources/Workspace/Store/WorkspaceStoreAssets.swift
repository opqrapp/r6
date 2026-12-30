import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension WorkspaceStore {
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
        var relation = FileManager.URLRelationship.other
        try files.getRelationship(&relation, ofDirectoryAt: url, toItemAt: target.deletingLastPathComponent())
        guard relation == .other else { throw WorkspaceIssue("보관 중인 원본 밖에 저장하세요.") }
        guard files.fileExists(atPath: target.path) else {
            return try files.copyItem(at: source, to: target)
        }
        guard inPlace || target.pathExtension.lowercased() != "r6",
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

    func assetPath(_ id: String) throws -> URL {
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

    static func verifiedPrivateAsset(_ file: URL, matches asset: SyncAsset) throws -> Bool {
        let copy = try digest(file)
        return copy.size == asset.size && copy.hash == asset.hash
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
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value else { throw WorkspaceStoreError.missingAsset }
        let mime = UTType(filenameExtension: source.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return try prepare(id: id, location: location, mime: mime, size: size) { output in
            try digest(source, copyingTo: output)
        }
    }

    private nonisolated static func prepare(id: String, location: URL, mime: String, size: Int64,
                                           write: (FileHandle) throws -> (size: Int64, hash: String)) throws -> PreparedAsset {
        let fd = open(location.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            // Publish the reference only after the complete, immutable copy is readable.
            let copied = try write(output)
            try output.synchronize()
            try output.close()
            guard size == copied.size, try digest(location) == copied else { throw WorkspaceStoreError.missingAsset }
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
        return try await publishAndVerify(copy)
    }

    @MainActor private func publishAndVerify(_ copy: PreparedAsset) async throws -> String {
        let stored = try publish(copy)
        if stored != copy.id {
            let original = try assetURL(stored)
            let verification = Task.detached(priority: .userInitiated) { @Sendable in
                try WorkspaceStore.digest(original).hash
            }
            guard try await verification.value == copy.hash else { throw WorkspaceStoreError.missingAsset }
        }
        return stored
    }

    @MainActor func importClipboardImage(_ data: Data, type: UTType,
                                        canPublish: @MainActor () -> Bool = { true }) async throws -> WorkspacePart {
        try Task.checkCancellation()
        guard data.count <= SyncAsset.maxSize else { throw WorkspaceIssue("이미지는 128 MiB까지 붙여넣을 수 있습니다.") }
        let id = UUID().uuidString
        let copy = try await Self.clipboardImages.prepare(data, type: type, id: id, location: assetPath(id))
        guard !Task.isCancelled, canPublish() else {
            try? FileManager.default.removeItem(at: copy.url)
            throw CancellationError()
        }
        let stored = try await publishAndVerify(copy)
        try Task.checkCancellation()
        let ext = type == .jpeg ? "jpg" : type == .png ? "png" : "tiff"
        return WorkspacePart(type: .image, assetID: stored, name: "붙여넣은 이미지." + ext)
    }

    // Serialize large decodes, including when the user cancels and pastes again immediately.
    private static let clipboardImages = ClipboardImages()

    private actor ClipboardImages {
        func prepare(_ data: Data, type: UTType, id: String, location: URL) throws -> PreparedAsset {
            try Task.checkCancellation()
            try autoreleasepool { try validate(data, type: type) }
            try Task.checkCancellation()
            guard let mime = type.preferredMIMEType else { throw WorkspaceStoreError.missingAsset }
            let size = Int64(data.count)
            return try WorkspaceStore.prepare(id: id, location: location, mime: mime, size: size) { output in
                try output.write(contentsOf: data)
                try Task.checkCancellation()
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                return (size, hash)
            }
        }

        private func validate(_ data: Data, type: UTType) throws {
            let invalid = WorkspaceIssue("이미지를 읽을 수 없습니다. 다시 복사해 주세요.")
            // ImageIO can decode truncated files without reporting an incomplete status.
            let pngIEND: [UInt8] = [0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]
            guard type == .png || type == .jpeg || type == .tiff,
                  type != .png || data.suffix(pngIEND.count).elementsEqual(pngIEND),
                  type != .jpeg || data.suffix(2).elementsEqual([0xff, 0xd9]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(source) as String? == type.identifier,
                  CGImageSourceGetStatus(source) == .statusComplete else { throw invalid }
            guard CGImageSourceGetCount(source) == 1 else {
                throw WorkspaceIssue("정지 이미지 한 장만 붙여넣을 수 있습니다.")
            }
            guard let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = metadata[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = metadata[kCGImagePropertyPixelHeight] as? Int, height > 0 else { throw invalid }
            let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
            guard !overflow, pixels <= 64_000_000 else {
                throw WorkspaceIssue("이미지가 너무 큽니다. 6,400만 픽셀 이하로 줄여 주세요.")
            }
            try Task.checkCancellation()
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceThumbnailMaxPixelSize: 960] as CFDictionary
            guard CGImageSourceCreateThumbnailAtIndex(source, 0, options) != nil,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw invalid }
        }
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
                let local = try assetURL(existing)
                // Without a staged copy, WorkspaceSync already verified this file before applying the event.
                if files[asset.hash] != nil { try asset.verify(local) }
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
