import Foundation

private func sameRow(_ a: Row, _ b: Row) -> Bool {
    a.id == b.id && a.depth == b.depth && a.style == b.style && a.language == b.language &&
        a.text.utf8.elementsEqual(b.text.utf8)
}

private func checkRows(_ rows: OutlineRows, against model: [Row]) {
    precondition(rows.indices == model.indices && rows.elementsEqual(model, by: sameRow))
    precondition(rows.maxDepth == (model.map(\.depth).max() ?? 0))
    let code = model.indices.filter { model[$0].style == .code }
    precondition(rows.hasCode == !code.isEmpty && rows.codeIndices() == code)
    let numbered = model.indices.filter { model[$0].style == .numbered }
    precondition(rows.numberedCount == numbered.count && rows.numberedIndices() == numbered)
    precondition(rows.hasChecked == model.contains { $0.style == .checked })
    precondition(rows.index(ofID: 0) == nil && rows.index(ofID: .max) == nil)
    precondition(rows.index(atUTF16: -1) == 0)
    for index in [0, model.count / 2, model.count] {
        var iterator = rows.makeIterator(startingAt: index)
        for row in model[index...] { precondition(sameRow(iterator.next()!, row)) }
        precondition(iterator.next() == nil)
    }
    var offset = 0
    for (index, row) in model.enumerated() {
        precondition(sameRow(rows[index], row) && rows.index(ofID: row.id) == index)
        precondition(rows.start(index) == offset)
        // Include surrogate pairs, combining sequences and the virtual final separator.
        for unit in 0...row.text.utf16.count {
            precondition(rows.index(atUTF16: offset + unit) == index)
        }
        offset += row.text.utf16.count + 1
        let next = model.indices[(index + 1)...].first { model[$0].depth <= row.depth }
        precondition(rows.boundary(from: index + 1, depth: row.depth) == (next ?? model.count))
        let previous = model[..<index].lastIndex { $0.depth <= row.depth }
        precondition(rows.previousBoundary(before: index, depth: row.depth) == previous)
    }
    precondition(rows.start(model.count) == offset)
    precondition(rows.index(atUTF16: offset) == max(0, model.count - 1))
    precondition(rows.boundary(from: 0, depth: -1) == model.count)
    precondition(rows.previousBoundary(before: model.count, depth: -1) == nil)
    precondition(rows.previousBoundary(before: model.count, depth: 0) == model.lastIndex { $0.depth == 0 })
}

func checkOutlineRows() {
    var seed: UInt64 = 6
    func pick(_ upper: Int) -> Int {
        precondition(upper > 0)
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int(seed >> 32) % upper
    }
    let texts = ["", "가", "가", "👩🏽‍💻", "e\u{301}", "공백\t끝"]
    let styles: [RowStyle] = [.normal, .heading2, .numbered, .checked, .code]
    var nextID: UInt64 = 1
    func makeRow(keeping id: UInt64? = nil) -> Row {
        let style = styles[pick(styles.count)]
        let text = texts[pick(texts.count)] + (style == .code ? "\u{2028}끝" : "")
        defer { nextID += 2 }
        return Row(id: id ?? nextID, depth: pick(8), text: text, style: style, language: style == .code ? "swift" : nil)
    }

    var rows = OutlineRows([])
    var model: [Row] = []
    checkRows(rows, against: model)
    func replace(_ range: Range<Int>, count: Int) {
        let added = (0..<count).map { _ in makeRow() }
        model.replaceSubrange(range, with: added)
        rows.replaceSubrange(range, with: added)
    }

    // Grow one edge at a time to force rotations in both directions. Then
    // remove most of one side, crossing multiple internal boundaries.
    for front in [true, false] {
        for _ in 0..<512 {
            let index = front ? 0 : model.count
            let row = makeRow()
            model.insert(row, at: index)
            rows.insert(row, at: index)
        }
        checkRows(rows, against: model)
        replace(front ? 0..<(model.count - 64) : 64..<model.count, count: 1)
        checkRows(rows, against: model)
    }
    replace(32..<33, count: 0)
    checkRows(rows, against: model)
    replace(31..<33, count: 1)
    checkRows(rows, against: model)

    replace(model.indices, count: 513)
    var history: [(OutlineRows, [Row])] = []
    for step in 0..<320 {
        if step.isMultiple(of: 16) { history.append((rows, model)) }
        let index = pick(model.count + 1)
        let length = min(model.count - index, pick(100))
        switch pick(5) {
        case 0:
            replace(index..<index, count: pick(48))
        case 1:
            replace(index..<(index + length), count: 0)
        case 2:
            replace(index..<(index + length), count: pick(96))
        case 3 where index < model.count:
            let removed = rows.remove(at: index)
            let expected = model.remove(at: index)
            precondition(sameRow(removed, expected) && rows.index(ofID: removed.id) == nil)
        case 4 where index < model.count:
            let replacement = makeRow(keeping: model[index].id)
            model[index] = replacement
            rows[index] = replacement
        default:
            replace(index..<index, count: 1)
        }
        precondition(rows.count == model.count && rows.elementsEqual(model, by: sameRow))
        if step.isMultiple(of: 16) {
            checkRows(rows, against: model)
            let saved = history[pick(history.count)]
            checkRows(saved.0, against: saved.1)
        }
    }
    checkRows(rows, against: model)
    replace(model.indices, count: 0)
    checkRows(rows, against: model)

    // A single marker controls the summary across several leaves, including
    // clearing the final code or numbered item after an in-place edit.
    model = (0...128).map { (index: Int) -> Row in
        let depth = index == 0 || index == 128 ? 0 : 1
        return Row(id: UInt64(index + 1), depth: depth, text: "")
    }
    rows.replaceSubrange(0..<0, with: model)
    for style in [RowStyle.code, .numbered, .checked, .normal] {
        let text = style == .code ? "👩🏽‍💻\u{2028}끝" : ""
        model[64].style = style
        model[64].text = text
        rows[64].style = style
        rows[64].text = text
        checkRows(rows, against: model)
    }
    for (version, expected) in history { checkRows(version, against: expected) }

    // Alternate short and long rotations across leaf boundaries, retaining the original for undo.
    replace(model.indices, count: 513)
    let original = (rows, model)
    func rotate(_ first: Int, _ middle: Int, _ last: Int) {
        let exchanged = Array(model[middle..<last]) + Array(model[first..<middle])
        model.replaceSubrange(first..<last, with: exchanged)
        rows.rotate(first, middle, last)
        precondition(rows.elementsEqual(model, by: sameRow))
    }
    rotate(0, 1, model.count)
    rotate(0, model.count - 1, model.count)
    rotate(63, 64, 65)
    rotate(0, 256, model.count)
    for step in 0..<128 {
        let middle = 1 + pick(model.count - 1)
        rotate(pick(middle), middle, middle + 1 + pick(model.count - middle))
        if step.isMultiple(of: 16) { checkRows(rows, against: model) }
    }
    checkRows(rows, against: model)
    checkRows(original.0, against: original.1)
}
