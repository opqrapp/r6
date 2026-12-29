import CryptoKit
import Foundation

private struct PrivateRow: Codable {
    let id: String
    let depth: Int
    let content: [WorkspacePart]
}

private struct PrivateFile: Codable {
    let id: String
    let asset: SyncAsset
    let bytes: Data
}

private struct PrivateArchive: Codable {
    let name: String
    let location: DraftLocation?
    let isSaved: Bool?
    let comments: [DraftComment]?
    let rows: [PrivateRow]
    let files: [PrivateFile]
}

struct PrivateTabContent: Sendable {
    let revision: Int64
    let byteCount: Int
    let name: String
    let location: DraftLocation?
    let isSaved: Bool
    let comments: [DraftComment]?
    let rows: [WorkspaceRow]
    let digest: String
    private let files: [PrivateFile]

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    init(data: Data, revision: Int64) throws {
        guard data.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
        let archive = try JSONDecoder().decode(PrivateArchive.self, from: data)
        guard !archive.rows.isEmpty, archive.rows.count <= SyncOperation.maxRows,
              archive.name.utf8.count <= 1024 else { throw SyncFailure.invalid }
        try WorkspaceStore.validateName(archive.name, parent: nil, in: [])
        var seen = Set<String>()
        var references = Set<String>()
        var depth = 0
        for row in archive.rows {
            guard UUID(uuidString: row.id) != nil, seen.insert(row.id).inserted,
                  (0...depth).contains(row.depth) else { throw SyncFailure.invalid }
            depth = row.depth + 1 // Depth is bounded by maxRows.
            for part in row.content {
                if let id = part.assetID { references.insert(id) }
            }
        }
        var hashes = Set<String>()
        for file in archive.files {
            try file.asset.validate()
            guard UUID(uuidString: file.id) != nil, references.remove(file.id) != nil,
                  hashes.insert(file.asset.hash).inserted, file.bytes.count == file.asset.size,
                  Self.hash(file.bytes) == file.asset.hash else { throw SyncFailure.invalid }
        }
        guard references.isEmpty else { throw SyncFailure.invalid }
        self.revision = revision
        byteCount = data.count
        digest = Self.hash(data)
        name = archive.name
        location = archive.location
        isSaved = archive.isSaved == true
        comments = archive.comments
        rows = archive.rows.map { WorkspaceRow(id: $0.id, depth: $0.depth, content: $0.content) }
        files = archive.files
    }

    @concurrent
    static func encoded(url: URL, id: String, revision: Int64) async throws -> (data: Data, digest: String) {
        let store = try WorkspaceStore(url: url, create: false, readOnly: true)
        let snapshot = try store.load(id)
        guard snapshot.revision == revision else { throw SyncFailure.busy }
        guard snapshot.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
        let name = try store.db.one("SELECT name FROM entries WHERE id=?", [id]) { try $0.string(0) }
        var files: [PrivateFile] = []
        var seen = Set<String>()
        var remaining = Int64(SyncOperation.maxBytes)
        let rows = try snapshot.rows.map { row in
            try Task.checkCancellation()
            for part in row.content {
                guard let key = part.assetID, seen.insert(key).inserted else { continue }
                let asset = try store.db.one("SELECT hash,size,format FROM assets WHERE id=?", [key]) {
                    try SyncAsset(hash: $0.string(0), size: $0.number(1), format: $0.string(2))
                }
                try asset.validate()
                guard asset.size <= remaining else { throw SyncFailure.size }
                remaining -= asset.size
                let bytes = try Data(contentsOf: store.assetURL(key), options: .mappedIfSafe)
                guard bytes.count == asset.size, Self.hash(bytes) == asset.hash else {
                    throw WorkspaceStoreError.missingAsset
                }
                files.append(PrivateFile(id: key, asset: asset, bytes: bytes))
            }
            return PrivateRow(id: row.id, depth: row.depth, content: row.content)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let location = try store.draftLocation(id)
        let isSaved = try store.savedDocumentIDs().contains(id)
        let comments = try CommentStore(store).draftComments(id)
        guard try store.privateRevision(id) == revision else { throw SyncFailure.busy }
        let archive = PrivateArchive(name: name, location: location, isSaved: isSaved ? true : nil,
                                     comments: comments, rows: rows, files: files)
        let data = try encoder.encode(archive)
        guard data.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
        return (data, Self.hash(data))
    }

    @concurrent
    func stageFiles() async throws -> [String: URL] {
        var staged = [String: URL]()
        do {
            for file in files {
                try Task.checkCancellation()
                let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
                try file.bytes.write(to: url, options: .withoutOverwriting)
                staged[file.asset.hash] = url
            }
            return staged
        } catch {
            for url in staged.values { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    func install(in store: WorkspaceStore, staged: [String: URL], installed: inout [URL]) throws -> [WorkspaceRow] {
        guard !files.isEmpty else { return rows }
        let ids = try store.installSyncAssets(files.map(\.asset), files: staged, installed: &installed)
        var mapping = [String: String]()
        for file in files { mapping[file.id] = ids[file.asset.hash] }
        return try rows.map { row in
            var result = row
            for index in row.content.indices {
                guard let old = row.content[index].assetID else { continue }
                guard let new = mapping[old] else { throw WorkspaceStoreError.missingAsset }
                result.content[index].assetID = new
            }
            return result
        }
    }
}
