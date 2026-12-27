import CryptoKit
import Foundation

struct WorkspaceAccount: Equatable, Sendable {
    let userID: String
    let organizationID: String
    let localOnly: Bool
    var documentID: String?
}

struct SyncBinding: Equatable, Sendable {
    let server: String
    let workspace: String
    let account: WorkspaceAccount?

    init(server: String, workspace: String, account: WorkspaceAccount? = nil) {
        self.server = server
        self.workspace = workspace
        self.account = account
    }
}

struct SyncAsset: Codable, Equatable, Sendable {
    let hash: String
    let size: Int64
    let format: String

    static let maxSize: Int64 = 128 << 20

    func validate() throws {
        guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              size >= 0, !format.isEmpty, !format.utf8.contains(0), format.utf8.count <= 255 else {
            throw WorkspaceStoreError.corrupt
        }
        guard size <= Self.maxSize else { throw SyncFailure.size }
    }
}

// Only the wire representation uses a content hash in place of a local asset UUID.
struct SyncRow: Codable, Equatable, Sendable {
    let id: String
    let parent: String?
    let rank: String
    let content: [WorkspacePart]
    let crdt: [CRDTSpan]?

    init(id: String, parent: String?, rank: String, content: [WorkspacePart], crdt: [CRDTSpan]? = nil) {
        self.id = id
        self.parent = parent
        self.rank = rank
        self.content = content
        self.crdt = crdt
    }

    private enum Legacy: String, CodingKey { case position }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: Legacy.self)
        id = try fields.decode(String.self, forKey: .id)
        parent = try fields.decodeIfPresent(String.self, forKey: .parent)
        content = try fields.decode([WorkspacePart].self, forKey: .content)
        if fields.contains(.crdt) {
            var source = try fields.nestedUnkeyedContainer(forKey: .crdt)
            guard source.count ?? 0 <= CRDTSpan.maxRuns else { throw SyncFailure.size }
            var spans: [CRDTSpan] = []
            while !source.isAtEnd {
                guard spans.count < CRDTSpan.maxRuns else { throw SyncFailure.size }
                spans.append(try source.decode(CRDTSpan.self))
            }
            try CRDTSpan.validate(spans, content: content)
            crdt = spans
        } else {
            crdt = nil
        }
        if old.contains(.position) {
            let position = try old.decode(Int64.self, forKey: .position)
            guard position >= 0, crdt == nil, !fields.contains(.rank) else { throw SyncFailure.invalid }
            rank = RowRank.legacy(position)
        } else {
            rank = try fields.decode(String.self, forKey: .rank)
            guard RowRank.valid(rank) else { throw SyncFailure.invalid }
        }
    }
}

struct SyncChange: Codable, Equatable, Sendable {
    let id: String
    var base: String?
    let kind: String
    let parent: String?
    var name: String
    let asset: String?
    let rows: [SyncRow]
    let removed: [String]
}

struct SyncOperation: Codable, Equatable, Sendable {
    static let maxBytes = 64 << 20
    static let maxEntries = 100_000
    static let maxRows = 250_000
    let workspace: String
    var operation: String
    let seed: Bool
    var changes: [SyncChange]
    let assets: [SyncAsset]

    // Keep the original UTF-8 in SQLite. Re-encoding on retry can change the receipt digest.
    func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    static func decode(_ payload: String) throws -> SyncOperation {
        try JSONDecoder().decode(Self.self, from: Data(payload.utf8))
    }

    func validate(for binding: SyncBinding) throws {
        guard workspace == binding.workspace, UUID(uuidString: operation)?.uuidString == operation,
              seed || !changes.isEmpty, Set(assets.map(\.hash)).count == assets.count else {
            throw SyncFailure.invalid
        }
        for asset in assets { try asset.validate() }
        if let document = binding.account?.documentID {
            guard changes.count == 1, let entry = changes.first, entry.id == document,
                  entry.kind == "document", entry.parent == nil else { throw SyncFailure.invalid }
        }
    }
}

// Decode and verify the exact wire bytes once, off the store's main actor.
struct SyncEvent: Decodable, Sendable {
    let seq: Int64
    let payload: String
    let operation: SyncOperation

    private enum CodingKeys: CodingKey { case seq, payload, digest }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(seq: fields.decode(Int64.self, forKey: .seq),
                      payload: fields.decode(String.self, forKey: .payload),
                      digest: fields.decode(String.self, forKey: .digest))
    }

    init(seq: Int64, payload: String, digest: String) throws {
        guard seq > 0, payload.utf8.count <= SyncOperation.maxBytes,
              digest == Self.hash(payload) else { throw SyncFailure.invalid }
        let decoded = try SyncOperation.decode(payload)
        guard decoded.seed == (seq == 1) else { throw SyncFailure.invalid }
        self.seq = seq
        self.payload = payload
        operation = decoded
    }

    static func hash(_ payload: String) -> String {
        SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct SyncPage: Decodable, Sendable {
    let events: [SyncEvent]
    let hasMore: Bool
    var supportsCRDT: Bool?
}

enum SyncStatus: Equatable {
    case checking, pending, synced, offline, conflict
    case stopped(String)
}

enum SyncFailure: LocalizedError {
    case invalid, authentication, size, textPosition, storage, temporary, busy
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalid: "서버의 응답이나 동기화 기록이 올바르지 않습니다."
        case .authentication: "로그인이 만료되었습니다. Google로 다시 로그인하세요."
        case .size: "동기화할 데이터가 한도를 넘었습니다. 큰 첨부 파일을 확인하거나 변경 내용을 나누어 저장해 주세요."
        case .textPosition: "같은 곳을 여러 번 수정해 글자 순서를 기록할 수 없습니다. 수정한 줄의 내용을 새 줄로 옮겨 주세요."
        case .storage: "서버의 저장 한도를 초과했습니다. 이 Mac에 미전송 작업을 보관합니다."
        case .temporary: "서버에 연결할 수 없습니다. 다시 시도합니다."
        case .busy: "편집이 끝난 후 원격 변경을 반영합니다."
        case .rejected(let status): "서버가 변경을 거부했습니다 (HTTP \(status))."
        }
    }
}
