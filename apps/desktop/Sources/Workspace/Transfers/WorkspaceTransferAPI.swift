import Foundation

struct WorkspaceTransferRequest: Encodable {
    let requestID = UUID().uuidString
    let destination: String
    let parent: String?
    let entries: [String]
    let move: Bool
    let sourceSeq: Int64
    let destinationSeq: Int64
    var `private`: [String: Int64]
    var preview = true
    var token: String?
    var approval: String?

    func send(from source: String, api: AccountAPI) async throws -> WorkspaceTransferResult {
        let body = try JSONEncoder().encode(self)
        guard body.count <= 16 << 10 else { throw SyncFailure.size }
        do {
            let path = "workspaces/\(source)/transfers"
            let data: Data
            do {
                data = try await api.send("POST", path: path, body: body)
            } catch let error as URLError where !preview && [.networkConnectionLost, .timedOut].contains(error.code) {
                // The first response may have been lost after the destination commit.
                // Reuse the exact body so the server can return that commit's receipt.
                data = try await api.send("POST", path: path, body: body)
            }
            let result = try AccountHTTP.decode(WorkspaceTransferResult.self, from: data)
            guard !result.token.isEmpty, token == nil || result.token == token,
                  Set(result.ids.values).count == result.ids.count,
                  result.ids.values.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }),
                  Set(result.ids.keys) == Set(result.names.keys) else { throw AccountError.invalid }
            return result
        } catch AccountError.rejected(403) {
            throw WorkspaceIssue("두 워크스페이스의 멤버만 이동하거나 복사할 수 있어요.")
        } catch AccountError.rejected(413) {
            throw SyncFailure.size
        } catch is URLError where !preview {
            throw WorkspaceIssue("서버 응답을 받지 못했어요. 다시 시도하기 전에 대상 폴더를 확인하세요.")
        }
    }
}

struct WorkspaceTransferResult: Decodable {
    let token: String
    let names: [String: String]
    let ids: [String: String]
    let externalLinks: Int
    var sourceShared: Bool?
    let sourceRetained: Bool
    var approval: String?
    var approvalID: String?
}

extension AccountAPI {
    func cancelTransfer(_ id: String, from source: String) async throws {
        let body = try JSONEncoder().encode(["id": id, "action": "cancel"])
        _ = try await send("POST", path: "workspaces/\(source)/transfer-approvals", body: body)
    }
}
