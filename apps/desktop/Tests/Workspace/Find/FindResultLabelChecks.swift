import Foundation

func checkFindResultLabels() throws {
    var headings = FindRowHeadings()
    func record(_ row: String, _ title: String, in document: String, under parent: String? = nil) {
        precondition(headings.insert(row, in: document, parent: parent, title: title))
    }
    // Out-of-order pages, different parents of the same phrase and duplicate parent headings.
    record("1", "검색 범위 정하기", in: "회의록", under: "mac")
    record("2", "검색 범위 정하기", in: "회의록", under: "web")
    record("3", "검색 결과", in: "주간 계획", under: "plan")
    record("4", "첨부", in: "자료실", under: "library")
    record("mac", "맥", in: "회의록")
    record("web", "웹", in: "회의록")
    record("plan", "디자인", in: "주간 계획")
    record("library", "디자인", in: "자료실")
    precondition(!headings.contains("mac", in: "자료실"))
    precondition(!headings.insert("mac", in: "회의록", parent: nil, title: "중복"))

    func source(_ document: String, _ target: FindItem.Target, anchor: String? = nil, space: String = "제품팀") -> FindItem {
        let id = FindItem.ID(workspaceID: space, documentID: document, target: target)
        return FindItem(id: id, path: space + " › 제품 › " + document, text: "검색",
                        anchor: anchor.map { .init(row: $0, offset: 0) })
    }
    let comment = FindItem.Target.comment(thread: "thread", message: "message")
    let attachment = FindItem.Target.attachment(row: "4", offset: 0, caption: false)
    var items = [
        source("회의록", .row(id: "1", offset: 0)),
        source("회의록", .row(id: "2", offset: 0)),
        source("주간 계획", .row(id: "3", offset: 0)),
        source("자료실", attachment),
        source("회의록", comment, anchor: "mac"),
        source("자료실", comment, anchor: "mac")
    ]
    try headings.apply(to: &items, documents: [:])
    precondition(items.map(\.displayPath) == [
        "회의록 › 맥", "회의록 › 웹", "주간 계획 › 디자인", "자료실 › 디자인", "회의록 › 맥", "자료실"
    ])
    precondition(items[0].path == "제품팀 › 제품 › 회의록" && items[0].fullPath == "제품팀 › 제품 › 회의록 › 맥")
    func hit(_ item: FindItem, _ offset: Int = 0) -> FindHit {
        FindHit(item: item, occurrence: offset, ranges: [NSRange(0..<2)])
    }
    var hits = items.map { hit($0) }
    hits.append(hit(items[0], 1))
    let labels = FindResultLabels(hits)
    let values = hits.enumerated().map { labels.label(for: $0.element, at: $0.offset) }
    precondition(values.map(\.compact) == ["맥", "웹", "주간 계획", "자료실", "맥", "자료실", "맥"])
    precondition(values.map(\.path) == hits.map(\.item.displayPath))
    precondition(values.compactMap(\.ordinal) == ["1/2", "2/2"])

    let repeated = [hit(items[3]), hit(source("자료실", attachment, space: "연구팀"))]
    let spaces = FindResultLabels(repeated)
    precondition(spaces.label(for: repeated[0], at: 0).ordinal == nil)
    precondition(spaces.label(for: repeated[1], at: 1).compact == "연구팀")
}
