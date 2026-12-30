#if R6_BLOOD_TESTS
import Foundation

@MainActor
func checkDesktopFind() throws {
    var snapshot = FindSnapshot()
    let row = WorkspaceRow(id: "행", depth: 0, content: [
        WorkspacePart(type: .text, text: "한글 😀 한글"),
        WorkspacePart(type: .file, name: "첨부파일.txt", caption: "문서 첨부")
    ])
    snapshot.append(row, in: "A", document: "노트", path: "회사 › 노트")
    snapshot.append("한글 토의", message: "답글", thread: "댓글", in: "A", document: "노트",
                    path: "회사 › 노트", anchor: .init(row: "행", offset: 0))
    snapshot.append(row, in: "B", document: "초안", path: "집 › 초안")
    let scope = FindDocumentID(workspaceID: "A", documentID: "노트")
    func run(_ term: String, _ flags: Int, _ kind: Int) throws -> FindResults {
        let query = DesktopFindQuery(term: term, flags: flags, kind: kind, limit: 100)
        let search = try query.search(scope)
        return FindMatcher.search(search.items(in: snapshot.items), query: term,
                                  options: search.options, limit: search.limit)
    }
    let hits = try run("한글", 1, 1)
    guard hits.hits.count == 2, hits.hits.last?.ranges.first == NSRange(location: 6, length: 2),
          try run("한글", 0, 1).hits.count == 4,
          try run("ㅎㄱ", 1, 1).hits.isEmpty == false,
          try run("한글", 1, 2).hits.count == 1,
          try run("첨부", 1, 3).hits.count == 2,
          try run("한. ", 9, 1).hits.count == 1,
          try run("(", 8, 0).error != nil else { throw WorkspaceIssue("검색 위치와 범위") }
    let page = DesktopService.findPage(hits, ticket: 27, partial: false)
    guard page.rows.count == 2, page.rows[1].op == 510, page.rows[1].a == 1, page.rows[1].b == 27 else {
        throw WorkspaceIssue("검색 결과 전송")
    }
    let cache = DesktopFind()
    let session = cache.begin(2, ticket: 27, revision: 3)
    session.hits = hits.hits
    guard try cache.hit(ticket: 27, index: "1", revision: 3) == hits.hits[1],
          (try? cache.hit(ticket: 27, index: "1", revision: 4)) == nil else {
        throw WorkspaceIssue("변경된 검색 권한")
    }
    session.previewIndex = 1
    session.preview = .success(Data())
    cache.cancel(2)
    guard session.previewIndex == nil, session.preview == nil else { throw WorkspaceIssue("미리보기 취소") }
    let empty = cache.catalog
    _ = cache.begin(2, ticket: 28, revision: 3)
    cache.cancel(2, composing: true)
    _ = cache.begin(2, ticket: 29, revision: 3)
    guard cache.catalog === empty else { throw WorkspaceIssue("검색어 변경 시 목록 유지") }
    _ = cache.begin(2, ticket: 30, revision: 4)
    guard cache.catalog !== empty else { throw WorkspaceIssue("검색 권한 변경 시 목록 폐기") }
    let authorized = cache.catalog
    cache.closePanel(2)
    guard cache.catalog !== authorized, (try? cache.session(ticket: 30, revision: 4)) != nil else {
        throw WorkspaceIssue("검색을 닫을 때 목록 해제 후 다음 찾기 유지")
    }
    let closed = cache.catalog
    cache.cancel(2)
    guard cache.catalog !== closed else { throw WorkspaceIssue("검색 취소 시 목록 폐기") }
    try checkSearchCatalog()
    try checkOtherWorkspacePreview()
    guard (try? cache.hit(ticket: 27, index: "1", revision: 3)) == nil else {
        throw WorkspaceIssue("닫은 검색 창")
    }
}
#endif
