import AppKit

func checkServerDocumentLinks() {
    checkServerInvitationLinks()
    let document = UUID().uuidString
    let key = String(repeating: "a", count: 64)
    let row = UUID().uuidString
    let path = document + "/" + key + "/" + row
    let prod = DocumentLink(document: document, key: key, row: row, server: .prod)!
    let beta = DocumentLink(document: document, key: key, row: row, server: .beta)!
    precondition(prod.string == "r6://open/" + path && beta.string == "r6://beta/" + path)
    precondition(prod != beta)
    for link in [prod, beta] {
        let url = URL(string: link.string)!
        precondition(DocumentLink(url, channel: .prod) == link)
        precondition(DocumentLink(url, channel: .dev) == nil)
    }
    let previous = URL(string: "r6-beta://open/" + path)!
    precondition(DocumentLink(previous, channel: .prod) == beta)
    for prefix in ["r6://foo/", "r6://open@beta/", "r6://beta:443/", "r6-beta://beta/", "r6-dev://open/"] {
        precondition(DocumentLink(URL(string: prefix + path)!, channel: .prod) == nil)
    }
    print("운영·베타 서버별 문서 링크와 이전 베타 링크 구분 통과")
}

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

// A paused comparison can be the first window when the primary copy has been closed.
@MainActor
func checkDocumentLinkWithComparison(_ app: WorkspaceApplication) async throws {
    guard let library = app.current, let original = app.windows.first, let id = original.remoteID,
          let initial = original.currentID else { throw SyncFailure.invalid }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "링크가 가리키는 행")])
    let document = try original.store.create(.document, name: "링크 대상", parent: nil, rows: [row])
    try original.refresh()
    original.syncUI.requestChanges()
    try await eventuallyShared("행 링크 대상 게시") { try original.store.pendingSync() == nil }
    let remote = try await library.verifiedWorkspace(id)
    guard let link = remote.link(to: document.id, row: row.id), let url = URL(string: link.string) else {
        throw SyncFailure.invalid
    }
    try await app.present(library.download(remote, to: library.destination("비교용")), library: library)
    await app.catalogRefresh?.value
    guard let comparison = app.windows.last, comparison !== original else { throw SyncFailure.invalid }
    defer { comparison.close() }
    comparison.syncUI.pause()
    try comparison.openDocument(initial)
    original.window?.performClose(nil)
    guard app.windows.count == 1 else { throw SyncFailure.invalid }

    func followLink() async throws -> WorkspaceWindow {
        app.application(NSApp, open: [url])
        await app.operation?.value
        await app.catalogRefresh?.value
        guard app.windows.count == 2, comparison.currentID == initial,
              let primary = app.windows.first(where: { $0.store.url == original.store.url }),
              primary.currentID == document.id, primary.editor?.workspaceRowID == row.id else {
            throw WorkspaceIssue("행 링크가 주 사본 대신 비교용 사본의 문서를 바꿨습니다.")
        }
        return primary
    }
    let reopened = try await followLink()
    try reopened.openDocument(initial)
    guard try await followLink() === reopened else { throw SyncFailure.invalid }
    print("비교용 사본을 유지한 채 행 링크로 주 사본 다시 열기와 기존 창 이동 통과")
}
