import AppKit

extension OutlineEditor {
    // A soft break is one UTF-16 unit. It belongs to the row even in a focused branch.
    private var codeSelection: (index: Int, range: NSRange)? {
        guard isEditable, !isOutlineMode, selectedRanges.count == 1 else { return nil }
        let range = selectedRange()
        let first = lines[line(at: range.location)]
        guard first.controls.style == .code, first.row == lines[line(at: NSMaxRange(range))].row else { return nil }
        return (first.row, NSRange(location: range.location - first.start, length: range.length))
    }

    override func insertLineBreak(_ sender: Any?) {
        finishComposition()
        if !insertCodeLine() { super.insertLineBreak(sender) }
    }

    func insertCodeLine() -> Bool {
        guard let (index, range) = codeSelection else { return false }
        let text = outline.rows[index].text as NSString
        let start = text.lineRange(for: range).location
        let left = text.substring(with: NSRange(location: start, length: range.location - start))
        let indent = left.prefix { $0 == " " || $0 == "\t" }
        replace(selectedRange(), with: "\u{2028}" + indent)
        return true
    }

    func indentCode(outdent: Bool) -> Bool {
        finishComposition()
        guard let (index, range) = codeSelection else { return false }
        if !outdent && range.length == 0 {
            replace(selectedRange(), with: "\t")
            return true
        }

        let row = outline.rows[index]
        let source = row.text as NSString
        var position = source.lineRange(for: range).location
        var text = source.substring(to: position)
        var start = range.location, end = NSMaxRange(range)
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

    // Joining a normal row to a code block consumes only the first remaining line.
    // The rest stays in the original block, including its children and formatting.
    func mergeCodeLine(from first: Int, through last: Int, merged: String, remaining: String, offset: Int) {
        guard isEditable else { return }
        assert(first < last && outline.rows[last].style == .code)
        do {
            let edits = [(first...(last - 1), merged), (last...last, remaining)]
            guard let (tree, _) = try outline.replacing(edits) else { return }
            replaceTree(tree, at: Selection(outline.rows[first].id, offset), name: "행 합치기")
        } catch {
            presentError(error)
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
