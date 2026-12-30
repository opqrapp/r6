import CoreGraphics
import Foundation

func checkFindScope() {
    func item(_ document: String, _ text: String, _ target: FindItem.Target, space: String = "제품팀") -> FindItem {
        let id = FindItem.ID(workspaceID: space, documentID: document, target: target)
        return FindItem(id: id, path: document, text: text)
    }
    let row = FindItem.Target.row(id: "맥", offset: 0)
    let items = [
        item("회의록", "검색 범위 정하기", row),
        item("회의록", "검색 범위 정하기", .row(id: "웹", offset: 0)),
        item("주간 계획", "검색 결과를 한 줄로 표시", row),
        item("사용성 조사", "최근 검색어는 다섯 개까지", row),
        item("피드백", "검색창은 항상 열어 둘까요?", .comment(thread: "1", message: "지수")),
        item("자료실", "통합 검색 시안", .attachment(row: "디자인", offset: 0, caption: false)),
        item("화면 문구", "처음 여는 경우와 조건에 맞지 않는 경우를 구별해 검색 결과가 없을 때", row),
        item("화면 문구", "검색 전에는 고정 항목을, 검색 후에는 결과를 표시한다.", .row(id: "상태", offset: 0)),
        item("개발 노트", "검색 속도 측정", row),
        item("개발 노트", "API 응답 확인", .row(id: "API", offset: 0)),
        item("개발 노트", "api 호출 결과 비교", .row(id: "api", offset: 0))
    ]
    let minutes = items[0].id.document
    let note = items[8].id.document
    func matches(_ search: FindSearch) -> [FindHit] {
        FindMatcher.search(search.items(in: items), query: search.query, options: search.options,
                           limit: search.limit, preferred: minutes, documentOrder: true).hits
    }

    let all = FindSearch(query: " 검색 ")
    let hits = matches(all)
    precondition(hits.count == 10 && hits.prefix(2).map(\.item) == Array(items.prefix(2)))
    let expected = Array(items.prefix(7)) + [items[7], items[7], items[8]]
    precondition(hits.map(\.item) == expected && hits[8].occurrence == 1)
    precondition(hits[8].ranges == [(items[7].text as NSString).range(of: "검색", options: .backwards)])
    precondition(matches(FindSearch(query: "검색", options: .init(wholeWord: true))).count == 8)
    precondition(matches(FindSearch(query: "검색", targetType: .body)).count == 8)
    precondition(matches(FindSearch(query: "검색", targetType: .comment)).map(\.item) == [items[4]])
    precondition(matches(FindSearch(query: "검색", targetType: .attachment)).map(\.item) == [items[5]])
    let current = FindSearch(query: all.query, scope: .current(minutes))
    precondition(!current.hasSameQuery(as: all) && matches(current).elementsEqual(hits.prefix(2)))
    let title = item("회의록", "회의록", .title)
    precondition(all.items(in: [title]) == [title] && current.items(in: [title]).isEmpty)
    precondition(FindSearch(targetType: .body).items(in: [title]).isEmpty)
    let duplicate = item("회의록", "검색 범위 정하기", row, space: "다른 팀")
    precondition(current.items(in: [duplicate] + items) == Array(items.prefix(2)))
    precondition(matches(current.inDocument(nil)).isEmpty)
    precondition(matches(current.inDocument(items[4].id.document)).first?.item == items[4])
    precondition(matches(current.inDocument(items[5].id.document)).first?.item == items[5])

    var pin = FindSearch(query: "API", scope: .current(note))
    precondition(matches(pin).count == 2)
    pin.options = FindOptions(matchCase: true, wholeWord: true, regex: true)
    precondition(matches(pin).map(\.item) == [items[9]])
    pin.selection = matches(pin).first?.id
    pin.scroll = NSPoint(x: 0, y: 180)
    pin.limit = 20_000
    let same = pin.inDocument(note)
    precondition(same.selection == pin.selection && same.scroll == pin.scroll && same.limit == pin.limit)
    let changed = pin.inDocument(minutes)
    precondition(changed.hasSameQuery(as: pin) && matches(changed).isEmpty)
    precondition(changed.selection == nil && changed.scroll == .zero && changed.limit == FindSearch.pageSize)
    precondition(all.inDocument(note).scope == .all)
    checkFindHistory(current)
    print("찾기 범위·필터 조합·일치 순서 10건·고정과 최근 검색·오류 복구 검사 통과")
}

private func checkFindHistory(_ current: FindSearch) {
    var history = FindHistory()
    history.record(FindSearch(query: "  "))
    precondition(history.recent.isEmpty)
    for query in ["피드백", "API", "워크스페이스", "한글", "회의", "API", "검색"] {
        history.record(FindSearch(query: query))
    }
    precondition(history.recent.map(\.query) == ["검색", "API", "회의", "한글", "워크스페이스"])
    history.record(FindSearch(query: " 검색 "))
    precondition(history.recent.count == 5 && history.recent[1].query == "API")
    var scoped = current
    scoped.targetType = .comment
    history.toggle(current)
    history.toggle(scoped)
    history.record(scoped)
    history.record(current)
    precondition(history.pins.count == 2 && history.recent.prefix(2).map(\.targetType) == [.all, .comment])
    history.toggle(current)
    precondition(history.pins.count == 1 && history.pinIndex(scoped) == 0)
    scoped.query = "검색["
    scoped.options = FindOptions(matchCase: true, wholeWord: true, regex: true)
    let error = FindMatcher.search([], query: scoped.query, options: scoped.options, limit: 0).error
    precondition(scoped.recovery(error: error) == .literal)
    let literal = scoped.recovering(.literal)
    precondition(literal.query == scoped.query && literal.targetType == .comment && literal.currentOnly)
    precondition(literal.options.matchCase && literal.options.wholeWord && !literal.options.regex)
    precondition(literal.recovery(error: nil) == .unfiltered)
    let unfiltered = literal.recovering(.unfiltered)
    precondition(!unfiltered.hasFilters && unfiltered.recovery(error: nil) == .everywhere)
    let everywhere = unfiltered.recovering(.everywhere)
    precondition(everywhere.scope == .all && everywhere.query == scoped.query && everywhere.recovery(error: nil) == .clear)
    precondition(!everywhere.recovering(.clear).hasQuery)
}
