@MainActor
func checkOutlineChanges() throws {
    @MainActor
    func check(_ old: Outline, _ new: Outline, _ before: Range<Int>, _ after: Range<Int>) {
        let edit = new.change(from: old)
        let undo = old.change(from: new)
        precondition(edit?.before == before && edit?.after == after)
        precondition(undo?.before == after && undo?.after == before)
    }

    let base = try Outline(preorder: [
        Row(id: 1, depth: 0, text: "앞"),
        Row(id: 2, depth: 0, text: "가나"),
        Row(id: 3, depth: 0, text: "뒤"),
        Row(id: 4, depth: 0, text: "code", style: .code),
    ])
    let reopened = try Outline(data: base.data())
    precondition(reopened.change(from: base) == nil && base.change(from: reopened) == nil)

    let copy = try base.copying()
    check(base, copy, 0..<0, 0..<0)
    try copy.setText("\u{1100}\u{1161}나", at: 1)
    check(base, copy, 1..<2, 1..<2)

    let (split, _) = try base.editing(.split, 1...1, "가\n나")!
    check(base, split, 1..<2, 1..<3)
    let (deleted, _) = try split.editing(.deleteRows, 2...2)!
    check(split, deleted, 2..<3, 2..<2)
    precondition(deleted.change(from: base) == nil && split.change(from: copy) == nil)

    // Postprocessing widens the edit against base and invalidates any copy of the previous split.
    try split.setLanguage("swift", at: 4)
    check(base, split, 1..<4, 1..<5)
    precondition(deleted.change(from: split) == nil && split.change(from: deleted) == nil)
    try split.setStyle(.heading1, at: 0)
    check(base, split, 0..<4, 0..<5)

    try base.setText("가나", at: 1)
    check(base, copy, 1..<2, 1..<2)
    try base.setText("수정", at: 1)
    precondition(copy.change(from: base) == nil && base.change(from: copy) == nil)
}
