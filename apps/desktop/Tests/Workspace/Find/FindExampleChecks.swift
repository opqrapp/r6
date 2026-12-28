#if !R6_RELEASE
import Foundation

@MainActor
func checkFindExample(in root: URL) async throws {
    let example = try FindExample(in: root)
    let store = example.store
    let source = FindSource(id: store.id, title: store.name, documentID: nil,
                            copy: .init(url: store.url, localID: store.id, binding: nil), endpoint: nil)
    var snapshot = try await source.local(editing: nil)
    let home = FindDocumentID(workspaceID: store.id, documentID: example.homeID)
    func results(_ query: String = FindExample.query, scope: FindSearch.Scope = .all, type: FindTarget = .all,
                 options: FindOptions = .init()) -> [FindHit] {
        let search = FindSearch(query: query, options: options, scope: scope, targetType: type)
        return FindMatcher.search(search.items(in: snapshot.items), query: search.query, options: search.options,
                                  limit: search.limit, preferred: home, documentOrder: true).hits
    }
    let hits = results()
    precondition(hits.map(\.item.displayPath) == [
        "회의록 › 맥", "회의록 › 웹", "주간 계획 › 디자인", "사용성 조사 › 인터뷰", "피드백 › 지수",
        "자료실 › 디자인", "화면 문구 › 빈 화면", "화면 문구 › 상태 전환", "화면 문구 › 상태 전환", "개발 노트 › 성능"
    ])
    precondition(hits[7].occurrence == 0 && hits[8].occurrence == 1 && hits[7].item.id == hits[8].item.id)
    precondition(hits[8].ranges == [(hits[8].item.text as NSString).range(of: "검색", options: .backwards)])
    precondition(results(scope: .current(home)) == Array(hits.prefix(2)))
    precondition(results(type: .body).count == 8 && results(options: .init(wholeWord: true)).count == 8)
    precondition(results(type: .comment) == [hits[4]] && results(type: .attachment) == [hits[5]])
    precondition(results("API").count == 2 && results("API", options: .init(matchCase: true)).count == 1)
    precondition(results("한글", scope: .current(home)).isEmpty)
    precondition(results("한글").map(\.item.displayPath) == ["주간 계획 › 개발"])
    precondition(results("디자인 회의").isEmpty && results("제품팀").isEmpty && results("개발 노트").isEmpty)
    precondition(FindExample.pins.map(\.query) == ["피드백", "API"] && FindExample.pins.last?.options.matchCase == true)
    precondition(FindExample.recent.map(\.query) == ["워크스페이스", "한글", "회의"])
    let minutes = try store.load(example.homeID)
    var rows = minutes.rows
    rows[5].content = [.init(type: .text, text: "범위 정하기")]
    _ = try store.save(example.homeID, revision: minutes.revision, rows: rows)
    snapshot = try await source.local(editing: nil)
    let refreshed = results()
    precondition(refreshed.count == 9 && hits[0].isSameOccurrence(as: refreshed.first))
    precondition(!refreshed.contains { hits[1].isSameOccurrence(as: $0) })
    precondition(hits[8].isSameOccurrence(as: refreshed[7]))
    print("제품팀 예시 문서 7개 저장·읽기, 일치 10건과 선택 삭제 후 9건의 경로·순번 검사 통과")
}
#endif
