import AppKit

@MainActor
func checkDocumentLinks(_ owner: WorkspaceLibrary, _ guest: WorkspaceLibrary, in window: WorkspaceWindow,
                        workspace: String, document: String, row: String) async throws -> DocumentLink {
    let original = try await owner.verifiedWorkspace(workspace)
    guard let link = original.link(to: document, row: row), let url = URL(string: link.string),
          DocumentLink(url) == link, !link.string.contains(workspace),
          !link.string.contains(guest.api.userID), !link.string.contains(owner.profile.email),
          let documentURL = original.link(to: document).flatMap({ URL(string: $0.string) }),
          DocumentLink(documentURL)?.row == nil else { throw SyncFailure.invalid }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    guard link.copy(to: board), board.string(forType: .string) == link.string,
          board.string(forType: .URL) == link.string else { throw SyncFailure.invalid }
    for invalid in [link.string + "?user=other", link.string + "#other", link.string + "/",
                    link.string.replacingOccurrences(of: "://open/", with: "://attacker@open/"),
                    link.string.replacingOccurrences(of: "://open/", with: "://open:80/"),
                    link.string.replacingOccurrences(of: link.key, with: "AB"),
                    "https://example.invalid/open/" + document + "/" + link.key] {
        if let url = URL(string: invalid), DocumentLink(url) != nil { throw SyncFailure.invalid }
    }
    let shared = try await guest.resolve(link)
    guard shared.id != workspace, shared.remote?.link(to: document, row: row) == link,
          shared.remote?.link(to: UUID().uuidString) == nil else { throw SyncFailure.invalid }
    try await window.visit(link)
    guard window.currentID == document, window.editor?.workspaceRowID == row, !window.canEdit else {
        throw WorkspaceIssue("보기 전용 계정에서 원래 행 링크가 열리지 않았습니다.")
    }
    let other = UUID().uuidString
    guard let privateLink = original.link(to: other) else { throw SyncFailure.invalid }
    try await checkDeniedLink(privateLink, in: guest)
    print("문서·행 링크, 서로 다른 초대 ID, 잘못된 URL과 권한 없는 문서 차단 통과")
    return link
}

@MainActor
func checkDeniedLink(_ link: DocumentLink, in library: WorkspaceLibrary) async throws {
    do {
        _ = try await library.resolve(link)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
}
