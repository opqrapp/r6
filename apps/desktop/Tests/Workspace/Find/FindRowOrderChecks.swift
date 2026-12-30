import Foundation

func checkFindRowOrder() throws {
    func item(_ target: FindItem.Target, text: String = "회의", at offset: Int? = nil) -> FindItem {
        let id = FindItem.ID(workspaceID: "내 공간", documentID: "메모", target: target)
        return FindItem(id: id, path: "메모", text: text,
                        anchor: offset.map { .init(row: "B", offset: $0) })
    }

    let last = item(.row(id: "A", offset: 0))
    let text = item(.row(id: "B", offset: 0), text: "앞장 회의와 회의")
    let name = item(.attachment(row: "B", offset: 9, caption: false))
    let caption = item(.attachment(row: "B", offset: 9, caption: true))
    let after = item(.row(id: "B", offset: 10), text: "끝 회의")
    let child = item(.row(id: "C", offset: 0))
    let first = item(.row(id: "Z", offset: 0))
    let middle = item(.comment(thread: "1", message: "1"), at: 5)
    let early = item(.comment(thread: "2", message: "2"), at: 0)
    let late = item(.comment(thread: "3", message: "3"), at: 11)
    let orphan = item(.comment(thread: "4", message: "4"))
    // ID order crosses the page boundary and puts the root after its descendants.
    var items = [last, text, name, caption, after, child, first, middle, late, early, orphan]
    var order = FindRowOrder()
    order.append(id: "A", document: "메모", parent: nil, previous: "Z", through: 1)
    order.append(id: "B", document: "메모", parent: "Z", previous: nil, through: 5)
    order.append(id: "C", document: "메모", parent: "D", previous: nil, through: 6)
    order.append(id: "D", document: "메모", parent: "Z", previous: "B", through: 6)
    order.append(id: "Z", document: "메모", parent: nil, previous: nil, through: 7)
    let applied = try order.apply(to: &items)
    precondition(applied && items == [first, text, name, caption, after, child, last, middle, late, early, orphan])

    // A server snapshot appends titles after resolving row offsets.
    let title = item(.title)
    items.append(title)
    let expected = [title, first, early, text, middle, text, name, caption, late, after, child, last, orphan]
    for (term, options) in [("회의", FindOptions()), ("ㅎㅇ", FindOptions()), ("회의", FindOptions(regex: true))] {
        for limit in 0...expected.count {
            let result = FindMatcher.search(items, query: term, options: options, limit: limit,
                                            preferred: first.id.document)
            precondition(result.hits.map(\.item).elementsEqual(expected.prefix(limit)))
            precondition(result.more == (limit < expected.count))
        }
    }

    var legacy = FindRowOrder()
    legacy.append(id: "A", document: "메모", parent: nil, previous: nil, through: 1)
    legacy.append(id: "B", document: "메모", parent: nil, previous: nil, through: 2)
    var original = [last, text]
    let accepted = try legacy.apply(to: &original)
    precondition(accepted && original == [last, text])

    var broken = FindRowOrder()
    broken.append(id: "A", document: "메모", parent: "B", previous: nil, through: 1)
    broken.append(id: "B", document: "메모", parent: "A", previous: nil, through: 2)
    let cyclic = try broken.apply(to: &original)
    precondition(!cyclic && original == [last, text])
    try checkFindResultLabels()
}
