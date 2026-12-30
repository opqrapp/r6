import Foundation

extension SyncEndpoint {
    func publication(_ path: String, preview: Bool = false,
                     mutation: PublicationRequest? = nil) async throws -> PublicationState {
        let query = preview ? [URLQueryItem(name: "preview", value: "1")] : []
        var message = try request(mutation == nil ? "GET" : "PUT", path, query: query)
        if let mutation {
            message.setValue("application/json", forHTTPHeaderField: "Content-Type")
            message.httpBody = try JSONEncoder().encode(mutation)
        }
        do {
            // At most two complete editions plus their file metadata. Preview
            // responses never contain the files themselves.
            let file = try await download(message, maximum: preview ? 160 << 20 : 4096)
            defer { try? FileManager.default.removeItem(at: file) }
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            return try PublicationState.decode(data, server: binding.server, preview: preview)
        } catch WorkspaceStoreError.conflict {
            throw PublicationFailure.conflict
        } catch SyncFailure.rejected(404) {
            throw WorkspaceIssue("문서의 첫 동기화와 서버의 웹 게시 지원 여부를 확인하세요.")
        } catch SyncFailure.rejected(403) {
            throw WorkspaceIssue("이 문서를 게시하거나 관리할 권한이 없습니다.")
        } catch SyncFailure.size {
            throw WorkspaceIssue("문서가 웹에 게시할 수 있는 크기를 넘었습니다.")
        } catch SyncFailure.storage {
            throw AccountError.storageLimit
        } catch SyncFailure.authentication {
            throw AccountError.authentication
        } catch SyncFailure.rejected(let code) {
            throw AccountError.rejected(code)
        } catch {
            if mutation != nil { throw PublicationFailure.uncertain }
            throw error
        }
    }
}
