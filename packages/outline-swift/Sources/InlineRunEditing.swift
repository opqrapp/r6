import Foundation

extension Outline {
    typealias SplitSelection = (rows: ClosedRange<Int>, selections: [NSRange])

    // A code boundary needs separate edits to preserve the code row's ID and language.
    // Its first line can move across that boundary, so remap styles over the whole selection.
    func restoreSplitRuns(from original: Outline, _ split: SplitSelection) throws {
        guard original.rows.indices.contains(split.rows.lowerBound), original.rows.indices.contains(split.rows.upperBound)
        else { throw CocoaError(.coderInvalidValue) }
        guard original.rows[split.rows].contains(where: { !$0.runs.isEmpty }) else { return }
        let following = original.rows.index(after: split.rows.upperBound)
        let upper = following == original.rows.endIndex ? rows.endIndex : rows.index(ofID: original.rows[following].id)
        guard let lower = rows.index(ofID: original.rows[split.rows.lowerBound].id),
              let upper, lower < upper else { throw CocoaError(.coderInvalidValue) }
        let before = original.rows.materialize(split.rows.lowerBound..<following)
        var after = rows.materialize(lower..<upper)
        for i in after.indices { after[i].runs = [] }
        Row.restoreRuns(from: before, into: &after, editing: 0...(before.count - 1), op: .replace,
                        replacing: split.selections)
        for i in after.indices { try setRuns(after[i].runs, at: lower + i) }
    }
}

extension Row {
    // Repeated text can have several equally valid diffs. Trust a caller's range
    // only when both surviving ends still match the original UTF-16 units.
    private func unchangedEnds(in replacement: String, replacing range: NSRange?) -> (Int, Int) {
        let before = text.utf16, after = replacement.utf16
        if let range, (text as NSString).containsInlineRange(range), before.count - range.length <= after.count {
            let suffix = before.count - NSMaxRange(range)
            if before.prefix(range.location).elementsEqual(after.prefix(range.location)),
               before.suffix(suffix).elementsEqual(after.suffix(suffix)) {
                return (range.location, suffix)
            }
        }
        var prefix = 0
        for (a, b) in zip(text.unicodeScalars, replacement.unicodeScalars) {
            guard a == b else { break }
            prefix += a.utf16.count
        }
        let limit = min(before.count, after.count) - prefix
        var suffix = 0
        for (a, b) in zip(text.unicodeScalars.reversed(), replacement.unicodeScalars.reversed()) {
            guard suffix < limit, a == b else { break }
            suffix += a.utf16.count
        }
        return (prefix, suffix)
    }

    // Only the first selection receives pasted text. Collapse all later deletions
    // in one pass over the ordered ranges and runs before remapping the first.
    private func removingLaterSelections(_ selections: [NSRange]) -> Row {
        guard selections.count > 1, let first = selections.first else { return self }
        let source = text as NSString
        guard source.containsInlineRange(first) else { return self }
        var kept = Row(id: id, depth: depth, text: "")
        var cursor = 0
        for cut in selections.dropFirst() {
            guard cut.location >= max(cursor, NSMaxRange(first)), source.containsInlineRange(cut) else { return self }
            kept.text += source.substring(with: NSRange(location: cursor, length: cut.location - cursor))
            cursor = NSMaxRange(cut)
        }
        kept.text += source.substring(from: cursor)

        var pending = selections.dropFirst()
        var removed = 0
        func position(_ offset: Int) -> Int {
            while let cut = pending.first, cut.location < offset {
                if offset < NSMaxRange(cut) { return cut.location - removed }
                removed += cut.length
                pending.removeFirst()
            }
            return offset - removed
        }
        for run in runs {
            let start = position(run.range.location)
            kept.runs.appendRun(from: start, to: position(NSMaxRange(run.range)), run.style)
        }
        return kept
    }

    func remappedRuns(to replacement: String, replacing selections: [NSRange]) -> [InlineRun] {
        guard !runs.isEmpty, !replacement.isEmpty else { return [] }
        let source = removingLaterSelections(selections)
        let (start, suffix) = source.unchangedEnds(in: replacement, replacing: selections.first)
        let oldEnd = source.text.utf16.count - suffix, newEnd = replacement.utf16.count - suffix
        var result: [InlineRun] = []
        for run in source.runs {
            let left = run.range.location, right = NSMaxRange(run.range)
            result.appendRun(from: left, to: min(start, right), run.style)
            // A boundary insertion must not extend the preceding link.
            if left < start && oldEnd < right {
                result.appendRun(from: start, to: newEnd, run.style)
            }
            if right > oldEnd {
                let first = newEnd + (max(left, oldEnd) - oldEnd)
                result.appendRun(from: first, to: newEnd + (right - oldEnd), run.style)
            }
        }
        return result
    }

    // Blood's transient edit window changes text, order and IDs. Carry Swift
    // attributes by identity except where one edit splits or joins paragraphs.
    static func restoreRuns(from before: [Row], into after: inout [Row], editing range: ClosedRange<Int>,
                            op: Edit, replacing selections: [NSRange]) {
        guard before.contains(where: { !$0.runs.isEmpty }) else { return }
        if op == .duplicate {
            assert(before.count == range.count && after.count - before.count == before.count)
            for i in after.indices { after[i].runs = before[i % before.count].runs }
            return
        }
        let affected: ClosedRange<Int>?
        switch op {
        case .backspace where range.lowerBound > 0:
            affected = before.index(before: range.lowerBound)...range.upperBound
        case .replace, .replaceParagraphs, .split, .splitChild, .paste:
            affected = range
        default:
            affected = nil
        }
        let original = Dictionary(uniqueKeysWithValues: before.indices.map { (before[$0].id, $0) })
        var changed: [Int] = []
        for i in after.indices {
            let old = original[after[i].id]
            if let affected, old.map(affected.contains) ?? true {
                changed.append(i)
            } else if let old, !after[i].text.isEmpty {
                after[i].runs = before[old].runs
            }
        }
        guard let affected, before[affected].contains(where: { !$0.runs.isEmpty }) else { return }
        // The final inserted paragraph can follow an untouched subtree.
        let oldText = before[affected].map(\.storedText).joined(separator: "\n")
        let newText = changed.map { after[$0].storedText }.joined(separator: "\n")
        var joined = Row(id: before[affected.lowerBound].id, depth: 0, text: oldText)
        var offset = 0
        for row in before[affected] {
            for run in row.runs {
                joined.runs.appendRun(from: offset + run.range.location, to: offset + NSMaxRange(run.range), run.style)
            }
            offset += row.text.utf16.count + 1
        }

        // Only a single normalized replacement leaves every surviving character in place.
        let unchanged = selections.count <= 1 && oldText.utf8.elementsEqual(newText.utf8)
        var runs = (unchanged ? joined.runs : joined.remappedRuns(to: newText, replacing: selections))[...]
        offset = 0
        for i in changed {
            let end = offset + after[i].text.utf16.count
            while let run = runs.first, run.range.location < end {
                let stop = NSMaxRange(run.range)
                after[i].runs.appendRun(from: max(run.range.location, offset) - offset,
                                        to: min(stop, end) - offset, run.style)
                if stop > end { break }
                runs.removeFirst()
            }
            offset = end + 1
        }
    }
}
