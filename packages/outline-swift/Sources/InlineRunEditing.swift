import Foundation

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

    func remappedRuns(to replacement: String, replacing range: NSRange?) -> [InlineRun] {
        guard !runs.isEmpty, !replacement.isEmpty else { return [] }
        let (start, suffix) = unchangedEnds(in: replacement, replacing: range)
        let oldEnd = text.utf16.count - suffix, newEnd = replacement.utf16.count - suffix
        var result: [InlineRun] = []
        for run in runs {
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
                            op: Edit, replacing selection: NSRange?) {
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

        var runs = joined.remappedRuns(to: newText, replacing: selection)[...]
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
