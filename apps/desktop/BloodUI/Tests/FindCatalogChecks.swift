#if R6_BLOOD_TESTS
import Foundation

@MainActor
func checkSearchCatalog() throws {
    let home = try DesktopService.shared.requireStore()
    let url = home.url.deletingLastPathComponent().appending(component: "찾기 목록.r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    let copy = FindSource.Copy(url: store.url, localID: store.id, binding: nil)
    let source = FindSource(id: store.id, title: store.name, documentID: nil, copy: copy, endpoint: nil)
    let catalog = DesktopFindCatalog()
    func rows(_ text: String) -> [WorkspaceRow] {
        [WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])]
    }

    func expect(_ texts: [String], hits: Int) throws {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                let items = try await catalog.local(source).merging(nil)
                guard await catalog.hits == hits, items.map(\.text).sorted() == texts.sorted() else {
                    throw WorkspaceIssue("검색 목록이 변경된 내용을 반영하지 않았습니다 · \(texts)")
                }
                result = .success(())
            } catch { result = .failure(error) }
        }
        let deadline = Date().addingTimeInterval(3)
        while result == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        guard let result else { task.cancel(); throw WorkspaceIssue("검색 목록 검사 시간 초과") }
        try result.get()
    }

    let document = try store.create(.document, name: "문서", parent: nil, rows: rows("첫 내용"))
    try expect(["첫 내용"], hits: 0)
    try expect(["첫 내용"], hits: 1)
    let writer = try WorkspaceStore(url: store.url, create: false)
    _ = try writer.save(document.id, revision: document.revision, rows: rows("외부 변경"))
    try expect(["외부 변경"], hits: 1)
    let personal = try store.privateTabStore()
    let draft = try personal.create(.document, name: "초안", parent: nil, rows: rows("개인"))
    try expect(["외부 변경", "개인"], hits: 1)
    try expect(["외부 변경", "개인"], hits: 2)
    _ = try personal.save(draft.id, revision: draft.revision, rows: rows("개인 수정"))
    try expect(["외부 변경", "개인 수정"], hits: 2)
    try checkSearchBatches(home: home, source: source)
}

// Two local fixtures exercise the same two-stage delivery without networking.
@MainActor
private func checkSearchBatches(home: WorkspaceStore, source: FindSource) throws {
    let service = DesktopService.shared
    let ticket = service.issueID()
    let session = service.finding.begin(3, ticket: ticket, revision: 0)
    defer { service.finding.cancel(3) }
    var initial: String?
    let center = NotificationCenter.default
    let observer = center.addObserver(forName: Notification.Name("R6DesktopFindReady"), object: nil, queue: nil) { note in
        guard note.userInfo?["ticket"] as? UInt64 == ticket else { return }
        MainActor.assumeIsolated {
            guard let current = try? service.finding.session(ticket: ticket, revision: 0),
                  let page = current.page, page.pending else { return }
            initial = page.identities.first
            _ = try? service.finding.poll(3, ticket: ticket, revision: 0)
        }
    }
    defer { center.removeObserver(observer) }
    let second = FindSource(id: "other", title: "다른 공간", documentID: nil, copy: source.copy, endpoint: nil)
    var result: Result<Void, Error>?
    let task = Task { @MainActor in
        do {
            try await service.searchPages(local: [source], online: [second], state: FindSearch(query: "외부"),
                                          preferred: nil, session: session, store: home)
            result = .success(())
        } catch { result = .failure(error) }
    }
    let deadline = Date().addingTimeInterval(3)
    while result == nil && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
    guard let result else { task.cancel(); throw WorkspaceIssue("두 단계 검색 시간 초과") }
    try result.get()
    guard let initial, let page = session.page, !page.pending, page.identities.count == 2,
          page.identities[0] == initial, page.rows[1].a == 1,
          session.hits.map({ $0.item.id.workspaceID }) == [source.id, second.id] else {
        throw WorkspaceIssue("두 번째 검색 결과가 기존 위치를 바꿨습니다.")
    }
    let results = FindResults(hits: [session.hits[0]], more: false)
    let limited = DesktopService.combinedSearch(results, results, limit: 1)
    guard limited.more, limited.hits == results.hits else { throw WorkspaceIssue("합친 검색 결과의 개수 제한") }
}
#endif
