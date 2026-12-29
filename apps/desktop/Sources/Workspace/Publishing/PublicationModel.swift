import Foundation

struct PublicationFile: Decodable, Equatable, Sendable {
    let size: Int64
}

struct PublicationRow: Decodable, Equatable, Sendable {
    let id: String
    let depth: Int
    let content: [WorkspacePart]
}

struct PublicationSnapshot: Decodable, Equatable, Sendable {
    let title: String
    let source: String
    let revision: String
    let rows: [PublicationRow]
    let files: [String: PublicationFile]

    func validate() throws {
        guard !title.isEmpty, !revision.isEmpty, Self.isDigest(source),
              (1...SyncOperation.maxRows).contains(rows.count) else { throw SyncFailure.invalid }
        var ids = Set<String>()
        var used = Set<String>()
        var nextDepth = 0
        for row in rows {
            guard UUID(uuidString: row.id) != nil, ids.insert(row.id).inserted,
                  (0...nextDepth).contains(row.depth) else { throw SyncFailure.invalid }
            nextDepth = row.depth + 1 // No greater than the bounded row count.
            for part in row.content {
                switch part.type {
                case .image, .file, .audio:
                    guard let key = part.assetID, Self.isDigest(key),
                          let file = files[key], (0...SyncAsset.maxSize).contains(file.size) else {
                        throw SyncFailure.invalid
                    }
                    used.insert(key)
                case .link:
                    guard part == WorkspacePart(type: .link) else { throw SyncFailure.invalid }
                case .text, .style: break
                }
            }
        }
        guard used.count == files.count else { throw SyncFailure.invalid }
    }

    static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct PublicationState: Decodable, Sendable {
    let version: String
    let path: String
    let locked: Bool
    let expiresAt: Int64
    let current: PublicationSnapshot?
    let posted: PublicationSnapshot?
    private(set) var url: URL?
    var active: Bool { !version.isEmpty }

    // Never open an arbitrary URL supplied by a response. A link stays on
    // the exact server that owns the authenticated workspace.
    private enum CodingKeys: CodingKey { case version, path, locked, expiresAt, current, posted }

    static func decode(_ data: Data, server: String, preview: Bool) throws -> Self {
        var state = try JSONDecoder().decode(Self.self, from: data)
        guard state.expiresAt >= 0, state.active == !state.path.isEmpty,
              preview == (state.current != nil), (preview && state.active) == (state.posted != nil) else {
            throw SyncFailure.invalid
        }
        if state.active {
            guard state.path.hasPrefix("/p/"), PublicationSnapshot.isDigest(String(state.path.dropFirst(3))),
                  let root = URL(string: server) else { throw SyncFailure.invalid }
            state.url = root.appending(path: String(state.path.dropFirst()))
        }
        try state.current?.validate()
        try state.posted?.validate()
        return state
    }
}

struct PublicationRequest: Encodable, Sendable {
    let action: String
    let version: String
    var source: String?
    var password: String?
    var expiresAt: Int64?
    var duration: Int64?

    var changesContent: Bool { action == "create" || action == "update" }
}

enum PublicationFailure: LocalizedError {
    case conflict, uncertain, pending

    var errorDescription: String? {
        switch self {
        case .conflict: "문서나 게시 상태가 달라졌습니다. 다시 확인하세요."
        case .uncertain: "응답을 받지 못했습니다. 게시 상태를 다시 확인하세요."
        case .pending: "이 문서의 저장과 동기화가 끝난 뒤 다시 확인하세요."
        }
    }
}
