import AppKit

/// A locator for an already authorized user. Links never contain a session, a
/// server address, a local path, or a guest's private workspace identifier.
struct DocumentLink: Equatable {
    let document: String
    let key: String
    let row: String?

    private static var scheme: String {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = types?.first?["CFBundleURLSchemes"] as? [String]
        return schemes?.first ?? "r6-dev"
    }

    var string: String {
        Self.scheme + "://open/" + document + "/" + key + (row.map { "/" + $0 } ?? "")
    }

    static func key(workspace: String, document: String) -> String {
        SyncEvent.hash("r6-doc-v1/" + workspace + "/" + document)
    }

    init?(document: String, key: String, row: String? = nil) {
        guard UUID(uuidString: document)?.uuidString == document,
              row.map({ UUID(uuidString: $0)?.uuidString == $0 }) ?? true,
              key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        self.document = document
        self.key = key
        self.row = row
    }

    init?(_ url: URL) {
        guard url.absoluteString.utf8.count <= 256, url.scheme == Self.scheme, url.host == "open" else { return nil }
        let path = url.pathComponents
        guard path.count == 3 || path.count == 4 else { return nil }
        self.init(document: path[1], key: path[2], row: path.count == 4 ? path[3] : nil)
        // Reject alternate encodings, authorities, query parameters and fragments.
        guard string == url.absoluteString else { return nil }
    }

    @MainActor
    func copy(to board: NSPasteboard = .general) -> Bool {
        board.clearContents()
        guard board.setString(string, forType: .string) else { return false }
        board.setString(string, forType: .URL)
        return true
    }
}

extension AccountWorkspace {
    func link(to document: String, row: String? = nil) -> DocumentLink? {
        guard published, role != nil, deleted != true else { return nil }
        if let documentID {
            guard documentID == document, let documentKey else { return nil }
            return DocumentLink(document: document, key: documentKey, row: row)
        }
        return DocumentLink(document: document, key: DocumentLink.key(workspace: id, document: document), row: row)
    }
}

extension WorkspaceLibrary {
    func resolve(_ link: DocumentLink) async throws -> WorkspaceChoice {
        // A cached offline copy is not sufficient evidence of a current grant.
        try await refreshForAccessCheck()
        guard !offline else { throw WorkspaceIssue("연결 후 다시 링크를 열어 주세요.") }
        let matches = available.filter { $0.link(to: link.document)?.key == link.key }
        guard matches.count == 1, let remote = matches.first,
              let choice = choices.first(where: { $0.id == remote.id && $0.remote != nil }) else {
            throw WorkspaceIssue("이 계정에서 열 수 없는 문서입니다. 소유자에게 초대를 요청하거나 로그인 계정을 확인하세요.")
        }
        // Validate the document as well as the space before opening a window.
        _ = try await api.members(in: ShareScope(workspace: remote.id, document: link.document))
        return choice
    }
}
