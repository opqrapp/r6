import Foundation

func checkFindMatcher() throws {
    func search(_ texts: [String], _ query: String, _ options: FindOptions = FindOptions(),
                limit: Int = 30) -> FindResults {
        let items = texts.enumerated().map { index, text in
            let id = FindItem.ID(workspaceID: "공간", documentID: String(index), target: .row(id: "첫째", offset: 0))
            return FindItem(id: id, path: "검색하지 않는 경로", text: text)
        }
        return FindMatcher.search(items, query: query, options: options, limit: limit)
    }

    let ranked = ["본문\nprjset", "Project Settings", "Team prjset", "PRJSET Config", "prjset", "Project Set"]
    let ordered = search(ranked, "  PRJSET ")
    precondition(ordered.hits.map(\.item.text) == [4, 3, 2, 5, 1, 0].map { ranked[$0] })
    precondition(ordered.hits[4].ranges == [NSRange(0..<2), NSRange(3..<4), NSRange(8..<11)])
    precondition(search(ranked, "경로").hits.isEmpty)
    let tie = search(["axbyc", "abxxc", "a-b-c", "axByC"], "abc")
    precondition(tie.hits.map(\.item.text) == ["a-b-c", "axByC", "abxxc", "axbyc"])
    let same = (1...50).map { "같은 행 \($0)" }
    for query in ["", " ", " \t\n"] {
        for options in [FindOptions(), FindOptions(regex: true)] {
            let blank = search(same, query, options)
            precondition(blank.hits.isEmpty && !blank.more && blank.error == nil)
        }
    }
    let last = search(same + ["같은 행"], "같은 행", limit: 1)
    precondition(last.more && last.hits.first?.item.text == "같은 행")
    precondition(search(same, "같은 행", limit: 50).more == false)
    precondition(search(same, "같은 행", limit: 0).more)
    precondition(search(same, "같은 행", limit: .max).hits.count == same.count)

    let source = "예산\n첫째 예산, 예산입니다.\n둘째 예산입니다."
    let passages = search([source], "예산")
    precondition(passages.hits.map(\.occurrence) == [0, 1, 2, 3])
    precondition(passages.hits.map(\.ranges) == [0, 6, 10, 20].map { [NSRange(location: $0, length: 2)] })
    precondition(Set(passages.hits.map(\.id)).count == 4)
    precondition(passages.hits.allSatisfy { $0.item.text == source && $0.item.path == "검색하지 않는 경로" })
    let paged = search([String(repeating: "예산 ", count: 65)], "예산", limit: 60)
    precondition(paged.more && paged.hits.last?.occurrence == 59)

    let unicode = ["👩‍💻회의록 Cafe\u{301} İ"]
    precondition(search(unicode, "ㅎㅇ").hits.first?.ranges == [NSRange(5..<9)])
    precondition(search(unicode, "회의").hits.first?.ranges == [NSRange(5..<9)])
    precondition(search(unicode, "fé").hits.first?.ranges == [NSRange(13..<16)])
    precondition(search(unicode, "i\u{307}").hits.first?.ranges == [NSRange(17..<18)])
    // The contraction and expansion cancel out in total length, but not at the middle letter.
    precondition(search(["e\u{301}b \u{344}"], "b").hits.first?.ranges == [NSRange(2..<3)])
    precondition(search(unicode, "💻").hits.first?.ranges == [NSRange(0..<5)])
    precondition(search(["회의 안건"], "ㅎㄱ").hits.first?.ranges == [NSRange(0..<1), NSRange(4..<5)])
    let repeated = ["회의 회의\n회의 ㅎㅇ"]
    let first = search(repeated, "ㅎㅇ", limit: 1)
    precondition(first.more && first.hits.first?.ranges == [NSRange(0..<2)])
    let matches = search(repeated, "ㅎㅇ").hits.map(\.ranges)
    precondition(matches == [[NSRange(0..<2)], [NSRange(3..<5)], [NSRange(9..<11)]])
    precondition(search(["메모\n회의 안건"], "ㅎㅇ").hits.isEmpty)
    precondition(search(["메모\n회의 안건"], "회건").hits.isEmpty)
    precondition(search(["메모\n회의 안건"], "회의").hits.first?.ranges == [NSRange(3..<5)])

    let whole = FindOptions(wholeWord: true)
    precondition(search(unicode, "ㅎㅇ", whole).hits.isEmpty)
    precondition(search(["xfoo-foo-foo"], "foo-foo", whole).hits.first?.ranges == [NSRange(5..<12)])
    let words = ["fooz foo_ foo\u{34f} \u{34f}foo 𐐀foo foo𐐀 foo2 foo ·foo!"]
    precondition(search(words, "foo", whole).hits.count == 2)
    let matchCase = FindOptions(matchCase: true)
    precondition(search(["CAFÉ Cafe\u{301} café"], "Café", matchCase).hits.first?.ranges == [NSRange(5..<10)])
    precondition(search(["Project Settings", "project settings"], "PS", matchCase).hits.count == 1)

    let regex = FindOptions(regex: true)
    precondition(search(same, " 행 ", regex).hits.first?.ranges == [NSRange(2..<5)])
    let lines = ["# TODO 0\nTODO 1\nTodo 2", "TODO 3"]
    let matched = search(lines, #"^todo \d$"#, regex)
    precondition(matched.hits.map(\.occurrence) == [0, 1, 0])
    precondition(matched.hits[1].ranges == [NSRange(16..<22)])
    precondition(search(lines, #"^todo \d$"#, regex, limit: 2).more)
    precondition(!search(lines, #"^todo \d$"#, regex, limit: 3).more)
    precondition(search(["👩‍💻 42 ID:42"], "(?<=ID:)42", regex).hits.first?.ranges == [NSRange(12..<14)])
    let combined = FindOptions(matchCase: true, wholeWord: true, regex: true)
    let raw = ["xfoobar foobar foo FOO AA AA_ aa"]
    precondition(search(raw, "foo|foobar", combined).hits.map(\.ranges) == [[NSRange(8..<14)], [NSRange(15..<18)]])
    precondition(search(raw, #"(A)\1"#, combined).hits.first?.ranges == [NSRange(23..<25)])
    precondition(search(raw, "a)(?:b", combined).error != nil)
    precondition(search(raw, "[", regex).error != nil)
    precondition(search(raw, "^", regex).error?.contains("표시할 텍스트") == true)
    precondition(search(raw, "missing", regex).error == nil)
    let deadline = FindMatcher.pattern(ordered.hits.map(\.item), query: ".*", options: regex,
                                       limit: 30, deadline: .now)
    precondition(deadline.error?.contains("시간") == true)
    checkPreferredFindDocument()
    checkFindScope()
    try checkFindRowOrder()
    print("전체 찾기 문서 순위·본문 순서·초성·구절별 위치·검색 옵션·페이지 검사 통과")
}

private func checkPreferredFindDocument() {
    let start = FindDocumentID(workspaceID: "개인", documentID: "주간")
    func row(_ space: String, _ document: String, _ id: String, _ text: String) -> FindItem {
        let key = FindItem.ID(workspaceID: space, documentID: document, target: .row(id: id, offset: 0))
        return FindItem(id: key, path: document, text: text)
    }
    let earlier = row("개인", "일정", "1", "회의록")
    let later = row("개인", "계획", "1", "회의 전 준비")
    let top = row("개인", "주간", "1", "주간 회의 회의")
    let bottom = row("개인", "주간", "2", "회의")
    // A perfect title after the first page can raise a document, but cannot precede its earlier rows.
    let team = (1...31).map { row("팀", "주간", String($0), "오전 회의") }
    let message = FindItem.ID(workspaceID: "팀", documentID: "주간", target: .comment(thread: "1", message: "1"))
    let comment = FindItem(id: message, path: "주간", text: "회의")
    let items = [earlier] + team + [top, bottom, later, comment]
    for (term, options) in [("회의", FindOptions()), ("ㅎㅇ", FindOptions()), ("회의", FindOptions(regex: true))] {
        let rest = options.regex ? [earlier] + team + [comment, later] : team + [comment, earlier, later]
        let expected = [top, top, bottom] + rest
        let page = FindMatcher.search(items, query: term, options: options, limit: 30, preferred: start)
        precondition(page.more && page.hits.map(\.item).elementsEqual(expected.prefix(30)))
        precondition(page.hits.prefix(3).map(\.occurrence) == [0, 1, 0])
        let full = FindMatcher.search(items, query: term, options: options, limit: 60, preferred: start)
        precondition(!full.more && full.hits.map(\.item) == expected)
        precondition(full.hits.prefix(30).elementsEqual(page.hits))
    }
}
