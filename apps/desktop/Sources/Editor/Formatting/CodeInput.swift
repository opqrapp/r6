import AppKit

extension OutlineEditor {
    // A soft break is one UTF-16 unit. It belongs to the row even in a focused branch.
    private func codeSelection(includingBreak: Bool = false) -> (index: Int, range: NSRange)? {
        guard isEditable, !isOutlineMode, selectedRanges.count == 1 else { return nil }
        let range = selectedRange()
        let first = lines[line(at: range.location)]
        let last = includingBreak ? selectedLines.upperBound : line(at: NSMaxRange(range))
        guard first.controls.style == .code, first.row == lines[last].row else { return nil }
        return (first.row, NSRange(location: range.location - first.start, length: range.length))
    }

    override func insertLineBreak(_ sender: Any?) {
        finishComposition()
        if !insertCodeLine() { super.insertLineBreak(sender) }
    }

    func insertCodeLine() -> Bool {
        guard let (index, range) = codeSelection() else { return false }
        let text = outline.rows[index].text as NSString
        let start = text.lineRange(for: range).location
        let left = text.substring(with: NSRange(location: start, length: range.location - start))
        let indent = left.prefix { $0 == " " || $0 == "\t" }
        replace(selectedRange(), with: "\u{2028}" + indent)
        return true
    }

    func indentCode(outdent: Bool) -> Bool {
        finishComposition()
        guard let (index, selected) = codeSelection(includingBreak: true) else { return false }
        if !outdent && selected.length == 0 {
            replace(selectedRange(), with: "\t")
            return true
        }

        let row = outline.rows[index]
        let source = row.text as NSString
        // A paragraph selection may include the outline separator. Keep it selected
        // without passing it to NSString or replacing it with a literal tab.
        var range = selected
        if NSMaxRange(range) > source.length { range.length -= 1 }
        var position = source.lineRange(for: range).location
        var text = source.substring(to: position)
        var start = range.location, end = NSMaxRange(selected)
        repeat {
            let line = source.lineRange(for: NSRange(location: position, length: 0))
            let body = source.substring(with: line)
            if outdent {
                let removed = body.hasPrefix("\t") ? 1 : body.prefix(4).prefix { $0 == " " }.count
                text += body.dropFirst(removed)
                start -= min(removed, max(0, range.location - position))
                end -= min(removed, NSMaxRange(range) - position)
            } else {
                text += "\t" + body
                if position <= range.location { start += 1 }
                end += 1
            }
            position = NSMaxRange(line)
        } while position < NSMaxRange(range)
        text += source.substring(from: position)
        let selection = Selection(row.id, start, end: end)
        changeText(text, at: index, before: self.selection(), restore: selection)
        return true
    }

    // Keep an unselected code suffix on its original row, with its language and children.
    // When deleting the boundary, only the first code line can join a non-code row.
    func replaceEndingInCode(from first: Int, through last: Int, prefix: String, value: String,
                             suffix: String, before: Selection? = nil) -> Bool {
        guard isEditable else { return false }
        assert(first < last && outline.rows[last].style == .code)
        let edits: [(ClosedRange<Int>, String)]
        let caret: Selection
        if let split = value.firstIndex(where: \.isNewline) {
            let head = prefix + String(value[..<split])
            let body = String(value[value.index(after: split)...]).codeLines
            edits = [(first...(last - 1), head), (last...last, body + suffix)]
            caret = Selection(outline.rows[last].id, body.utf16.count)
        } else {
            let head = prefix + value
            caret = Selection(outline.rows[first].id, head.utf16.count)
            if outline.rows[first].style != .code, let split = suffix.firstIndex(of: "\u{2028}") {
                let remaining = String(suffix[suffix.index(after: split)...])
                edits = [(first...(last - 1), head + String(suffix[..<split])), (last...last, remaining)]
            } else {
                edits = [(first...last, head + suffix)]
            }
        }
        do {
            guard let (tree, _) = try outline.replacing(edits) else { return false }
            if tree === outline {
                present(outline, at: caret)
                return true
            }
            if before == nil && value.isEmpty && protectRemovedParent(at: last, in: tree) { return false }
            replaceTree(tree, at: caret, name: "편집", original: before)
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func unwrapCode(at index: Int) {
        let row = outline.rows[index]
        guard isEditable else { return }
        guard focusID != row.id else {
            warn("여러 행으로 나누려면 ↖로 먼저 돌아가세요.")
            return
        }
        do {
            guard let (tree, _) = try outline.editing(.replace, index...index, row.storedText) else { return }
            try tree.setStyle(.normal, at: index)
            replaceTree(tree, at: Selection(row.id, 0), name: "코드 블록 해제")
        } catch {
            presentError(error)
        }
    }
}
