#if R6_BLOOD_TESTS
import Foundation

@MainActor
func checkOtherWorkspacePreview() throws {
    struct Preview: Decodable {
        struct Mark: Decodable {
            let row: Int
            let start: Int
            let selected: Bool
        }
        let body: String
        let start, length: Int
        let marks: [Mark]
    }
    let service = DesktopService.shared
    let home = try service.requireStore()
    let initial = service.selected
    let url = home.url.deletingLastPathComponent().appending(component: "검색 대상.r6workspace")
    let other = try WorkspaceStore(url: url, create: true)
    let rows = (0..<30).map { index in
        WorkspaceRow(depth: index == 0 ? 0 : 1, content: [
            .init(type: .text, text: index == 14 ? "한글 😀 한글" : "행 \(index)")
        ])
    }
    let entry = try other.create(.document, name: "타 공간의 문서", parent: nil, rows: rows)
    let snapshot = try other.load(entry.id)
    var items = FindSnapshot()
    for row in snapshot.rows { items.append(row, in: other.id, document: entry.id, path: entry.name) }
    let hits = FindMatcher.search(items.items, query: "한글", options: .init(), limit: 100).hits
    guard hits.count == 2 else { throw WorkspaceIssue("검색 일치 범위") }
    let session = service.finding.begin(0, ticket: service.issueID(), revision: 0)
    defer { service.finding.cancel(0) }
    session.hits = hits
    let data = try service.previewDocument(entry: entry, store: other, hit: hits[1], session: session)
    let preview = try JSONDecoder().decode(Preview.self, from: data)
    let tree = try Outline(data: Data(preview.body.utf8))
    guard tree.rows.count == rows.count, tree.rows.first?.text == "행 0", tree.rows.last?.text == "행 29",
          tree.rows[14].depth == 1, preview.start == 6, preview.length == 2,
          preview.marks.count == 2, preview.marks[0].row == 14, !preview.marks[0].selected,
          preview.marks[1].selected, preview.marks[1].start == 6,
          service.selected == initial, service.documents[entry.id] == nil, try service.requireStore() === home else {
        throw WorkspaceIssue("타 공간 전체 문서 및 미리보기 위치")
    }
    var modified = snapshot.rows
    modified[14] = WorkspaceRow(id: snapshot.rows[14].id, depth: 1, content: [.init(type: .text, text: "다른 내용")])
    _ = try other.save(entry.id, revision: snapshot.revision, rows: modified)
    guard (try? service.previewDocument(entry: entry, store: other, hit: hits[1], session: session)) == nil else {
        throw WorkspaceIssue("바뀐 검색 결과를 표시했습니다.")
    }
}
#endif

#if R6_BLOOD_TESTS
extension ServiceChecks {
    func checkFindPicture(in store: WorkspaceStore, document id: UInt64, original: UInt64) throws {
        struct Preview: Decodable {
            struct Label: Decodable {
                struct Photo: Decodable { let document, key: UInt64 }
                let image: Photo?
            }
            let tokens: [Label]
        }
        let ticket = service.issueID()
        let session = service.finding.begin(0, ticket: ticket, revision: 0)
        defer { service.finding.cancel(0) }
        let entry = try service.entry(id)
        let data = try service.previewDocument(entry: entry, store: store, session: session)
        let page = try JSONDecoder().decode(Preview.self, from: data)
        guard let photo = page.tokens.first?.image else { throw WorkspaceStoreError.missingAsset }
        try check(photo.document == ticket && photo.key != original)
        try check(service.thumbnail(document: ticket, key: photo.key)?.width == 960)
        session.cancelPreview()
        try check(service.thumbnail(document: ticket, key: photo.key) == nil)
        try check(service.thumbnail(document: id, key: original) != nil)
    }
}
#endif
