import AppKit

extension OutlineEditor {
    // Offsets are UTF-16 positions within stable rows, never offsets into Blood strings.
    struct Selection {
        let first: UInt64
        let last: UInt64
        let start: Int
        let end: Int
        let outline: Bool
        let reversed: Bool?
        var affinity: NSSelectionAffinity?
        var additional: [Selection] = []

        init(_ id: UInt64, _ offset: Int, through last: UInt64? = nil, end: Int? = nil,
             outline: Bool = false, reversed: Bool? = nil) {
            first = id
            self.last = last ?? id
            start = offset
            self.end = end ?? offset
            self.outline = outline
            self.reversed = reversed
        }
    }

    func line(at location: Int) -> Int {
        if let rows = lines.direct { return rows.index(atUTF16: location) }
        var low = 0, high = lines.count
        while high - low > 1 {
            let mid = (low + high) / 2
            if lines[mid].start <= location { low = mid } else { high = mid }
        }
        return low
    }

    func selection() -> Selection {
        func part(_ range: NSRange) -> Selection {
            let touched = lineRange(range)
            let first = lines[touched.lowerBound]
            let last = lines[touched.upperBound]
            return Selection(outline.rows[first.row].id, range.location - first.start,
                             through: outline.rows[last.row].id, end: NSMaxRange(range) - last.start,
                             outline: isOutlineMode, reversed: selectingUp)
        }
        var result = part(selectedRange())
        if selectedRanges.count > 1 { result.additional = selectedRanges.dropFirst().map { part($0.rangeValue) } }
        return result
    }

    // A selection ending at a line break travels with that line, even after reordering.
    func lineRange(_ range: NSRange) -> ClosedRange<Int> {
        let end = NSMaxRange(range)
        let last = range.length > 0 && selectingUp == nil ? end - 1 : end
        return line(at: range.location)...line(at: last)
    }

    var selectedLines: ClosedRange<Int> { lineRange(selectedRange()) }
    var workspaceRowID: String? { workspace?.ids[outline.rows[lines[selectedLines.lowerBound].row].id] }

    // Merge adjacent selections, never the intervening unselected rows.
    var selectedLineGroups: [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        for value in selectedRanges {
            let range = lineRange(value.rangeValue)
            if let last = result.last, range.lowerBound <= last.upperBound + 1 {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        assert(!result.isEmpty)
        return result
    }

    func textRange(_ range: ClosedRange<Int>, includingBreak: Bool = false) -> NSRange {
        assert(lines.indices.contains(range.lowerBound) && lines.indices.contains(range.upperBound))
        let start = lines[range.lowerBound].start
        let last = lines[range.upperBound]
        let end = includingBreak && range.upperBound + 1 < lines.count
            ? lines[range.upperBound + 1].start : last.start + outline.rows[last.row].text.utf16.count
        return NSRange(location: start, length: end - start)
    }

    func visibleIndex(ofID id: UInt64) -> Int? {
        guard let row = outline.rows.index(ofID: id) else { return nil }
        return lines.index(ofRow: row)
    }

    func restore(_ caret: Selection) {
        isOutlineMode = caret.outline
        selectingUp = caret.reversed
        selectionHistory.removeAll()
        func range(for part: Selection) -> NSRange? {
            guard let first = visibleIndex(ofID: part.first),
                  let last = part.last == part.first ? first : visibleIndex(ofID: part.last) else { return nil }
            let a = lines[first], b = lines[last]
            // Row selection runs from before the first row to after the last, even when they cross.
            if isOutlineMode && last < first {
                if last + 1 == first { return NSRange(location: a.start, length: 0) }
                if caret.additional.isEmpty { selectingUp = !(part.reversed ?? false) }
                return textRange((last + 1)...(first - 1), includingBreak: selectingUp == nil)
            }
            let start = a.start + min(part.start, outline.rows[a.row].text.utf16.count)
            let length = outline.rows[b.row].text.utf16.count
            let end = b.start + min(part.end, lines.last?.row == b.row ? length : length + 1)
            return NSRange(location: min(start, end), length: abs(end - start))
        }
        guard let primary = range(for: caret) else { return }
        if let affinity = caret.affinity, primary.length == 0, caret.additional.isEmpty {
            setSelectedRange(primary, affinity: affinity, stillSelecting: false)
        } else if caret.additional.isEmpty {
            setSelectedRange(primary)
        } else {
            // A dragged endpoint may also reorder or overlap disjoint text selections.
            let parts = [primary] + caret.additional.compactMap(range(for:))
            var ranges: [NSRange] = []
            for part in parts.sorted(by: { $0.location < $1.location }) {
                if let last = ranges.last, part.location < NSMaxRange(last) || part.location == last.location {
                    ranges[ranges.count - 1] = NSUnionRange(last, part)
                } else {
                    ranges.append(part)
                }
            }
            setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
        }
    }
}

extension OutlineEditor {
    func hasChildren(_ row: Int) -> Bool {
        row + 1 < outline.rows.count && outline.rows[row + 1].depth > outline.rows[row].depth
    }

    func branch(_ index: Int) -> Range<Int> {
        let rows = outline.rows
        let end = rows.boundary(from: index + 1, depth: rows[index].depth)
        return index..<end
    }

    // The last selected row at minimum depth contains the entire remaining selection.
    func branchLines(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        let depth = lines[range].reduce(Int.max) { min($0, outline.rows[$1.row].depth) }
        if let rows = lines.direct {
            let limit = rows.boundary(from: range.upperBound + 1, depth: depth)
            return range.lowerBound...(limit - 1)
        }
        var end = range.upperBound
        while end < lines.count - 1 && outline.rows[lines[end + 1].row].depth > depth { end += 1 }
        return range.lowerBound...end
    }
}
