import AppKit

extension OutlineEditor {
    // A soft break is one UTF-16 unit. It belongs to the row even in a focused branch.
    private func codeIndentationSelection() -> (index: Int, ranges: [NSRange])? {
        guard canEditVisibleRows, !isOutlineMode, let last = selectedRanges.last?.rangeValue else { return nil }
        let first = lines[line(at: selectedRange().location)]
        let end = lineRange(last).upperBound
        guard first.controls.style == .code, first.row == lines[end].row else { return nil }
        let ranges = selectedRanges.map {
            NSRange(location: $0.rangeValue.location - first.start, length: $0.rangeValue.length)
        }
        return (first.row, ranges)
    }

    override func insertLineBreak(_ sender: Any?) {
        finishComposition()
        if !insertCodeLine() { super.insertLineBreak(sender) }
    }

    func insertCodeLine() -> Bool {
        // Return edits the primary range, even when a secondary selection is in another row.
        guard canEditVisibleRows, !isOutlineMode else { return false }
        let selection = selectedRange()
        let line = lines[line(at: selection.location)]
        guard line.controls.style == .code else { return false }
        let range = NSRange(location: selection.location - line.start, length: selection.length)
        let text = outline.rows[line.row].text as NSString
        guard NSMaxRange(range) <= text.length else { return false }
        let start = text.lineRange(for: range).location
        let left = text.substring(with: NSRange(location: start, length: range.location - start))
        let indent = left.prefix { $0 == " " || $0 == "\t" }
        let inserted = "\u{2028}" + indent
        let secondary = selection.length == 0 ? selectedRanges.dropFirst() : []
        replace(selection, with: String(inserted))
        shiftSecondarySelections(secondary, after: selection.location, by: inserted.utf16.count)
        return true
    }

    func indentCode(outdent: Bool) -> Bool {
        finishComposition()
        guard let (index, ranges) = codeIndentationSelection() else { return false }
        if !outdent && ranges.count == 1 && ranges.first?.length == 0 {
            replace(selectedRange(), with: "\t")
            return true
        }

        let row = outline.rows[index]
        let source = row.text as NSString
        var edits = ArraySlice<NSRange>()
        for selected in ranges {
            // Keep a selected outline separator outside the code buffer.
            var range = selected
            if NSMaxRange(range) > source.length { range.length -= 1 }
            var position = source.lineRange(for: range).location
            repeat {
                let line = source.lineRange(for: NSRange(location: position, length: 0))
                position = NSMaxRange(line)
                // Two selections can touch the same logical line.
                if edits.last?.location == line.location { continue }
                var removed = 0
                if outdent {
                    let body = source.substring(with: line)
                    removed = body.hasPrefix("\t") ? 1 : body.prefix(4).prefix { $0 == " " }.count
                }
                edits.append(NSRange(location: line.location, length: removed))
            } while position < NSMaxRange(range)
        }
        let replacement = outdent ? "" : "\t"
        var text = ""
        var cursor = 0
        for edit in edits {
            text += source.substring(with: NSRange(location: cursor, length: edit.location - cursor))
            text += replacement
            cursor = NSMaxRange(edit)
        }
        text += source.substring(from: cursor)

        // AppKit's ranges are ordered. Walk each edit once, clamping a caret
        // inside removed indentation to the new beginning of that line.
        var shift = 0
        func adjusted(_ offset: Int, start: Bool) -> Int {
            while let edit = edits.first, edit.location < offset || (start && edit.location == offset) {
                if offset < NSMaxRange(edit) { return edit.location + shift }
                shift += replacement.utf16.count - edit.length
                edits.removeFirst()
            }
            return offset + shift
        }
        let parts = ranges.map { range in
            let start = adjusted(range.location, start: true)
            return Selection(row.id, start, end: adjusted(NSMaxRange(range), start: false))
        }
        guard var selection = parts.first else { return true }
        selection.additional = Array(parts.dropFirst())
        changeText(text, at: index, before: self.selection(), restore: selection)
        return true
    }

    // Keep an unselected code suffix on its original row, with its language and children.
    // When deleting the boundary, only the first code line can join a non-code row.
    func replaceEndingInCode(from first: Int, through last: Int, prefix: String, value: String,
                             suffix: String, replacing selection: NSRange, before: Selection? = nil) -> Bool {
        guard canEditVisibleRows else { return false }
        assert(first < last && outline.rows[last].style == .code)
        let edits: [Outline.Replacement]
        let caret: Selection
        if let split = value.firstIndex(where: \.isNewline) {
            let head = prefix + String(value[..<split])
            let body = String(value[value.index(after: split)...]).codeLines
            edits = [(first...(last - 1), head, []), (last...last, body + suffix, [])]
            caret = Selection(outline.rows[last].id, body.utf16.count)
        } else {
            let head = prefix + value
            caret = Selection(outline.rows[first].id, head.utf16.count)
            if outline.rows[first].style != .code, let split = suffix.firstIndex(of: "\u{2028}") {
                let remaining = String(suffix[suffix.index(after: split)...])
                edits = [(first...(last - 1), head + String(suffix[..<split]), []), (last...last, remaining, [])]
            } else {
                edits = [(first...last, head + suffix, [selection])]
            }
        }
        do {
            let splits: [Outline.SplitSelection] = edits.count == 1 ? [] : [(first...last, [selection])]
            guard let (tree, _) = try outline.replacing(edits, splits: splits) else { return false }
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
        guard canEditVisibleRows else { return }
        guard focusID != row.id else {
            warn("여러 행으로 나누려면 먼저 ‘\(DesktopCommand.focusOut.current.toolTip)’ 명령을 실행하세요.")
            return
        }
        do {
            guard let (tree, _) = try outline.editing(.replaceParagraphs, index...index, row.storedText) else { return }
            try tree.setStyle(.normal, at: index)
            // New lines precede existing children. Never hide them inside a folded block.
            replaceTree(tree, at: Selection(row.id, 0), name: "코드 블록 해제", expanding: [row.id])
        } catch {
            presentError(error)
        }
    }
}
