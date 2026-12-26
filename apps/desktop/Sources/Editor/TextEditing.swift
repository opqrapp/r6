import AppKit

extension OutlineEditor {
    func warn(_ text: String) {
        window?.subtitle = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.window?.subtitle == text { self?.window?.subtitle = "" }
        }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func replace(_ range: NSRange, with value: String, newline: Bool = false) {
        guard !protect(range) else { return }
        let a = lines[line(at: range.location)]
        let b = lines[line(at: NSMaxRange(range))]
        let first = outline.rows[a.row]
        let last = outline.rows[b.row]
        let start = range.location - a.start
        let end = NSMaxRange(range) - b.start
        guard let left = Range(NSRange(location: 0, length: start), in: first.text),
              let right = Range(NSRange(location: end, length: last.text.utf16.count - end), in: last.text) else { return }
        let inCode = a.row == b.row && first.style == .code
        let inserted = inCode ? [value.codeLines[...]] : value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let replacement = inserted.joined(separator: "\n")
        // A successful identical replacement still consumes the selection. A rejected edit must not.
        if range.length == replacement.utf16.count, let storage = textStorage,
           sourceText(storage, range).utf8.elementsEqual(replacement.utf8) {
            endTypingGroup()
            let caret = NSRange(location: NSMaxRange(range), length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
            return
        }
        if a.row != b.row && last.style == .code {
            _ = replaceEndingInCode(from: a.row, through: b.row, prefix: String(first.text[left]),
                                    value: replacement, suffix: String(last.text[right]))
            return
        }
        let offset = (inserted.count > 1 ? 0 : start) + (inserted.last?.utf16.count ?? 0)
        let text = first.text[left] + replacement + last.text[right]
        let split = newline && a.row == b.row && !inCode
        let child = start > 0 && a.controls.parent && !a.controls.collapsed
        let op: Edit = split ? (child ? .splitChild : .split) : .replace
        perform(op, range: a.row...b.row, text: String(text), offset: offset)
    }

    private func perform(_ op: Edit, range: ClosedRange<Int>, text: String = "", offset: Int) {
        guard isEditable else { return }
        if focusID != nil, range.lowerBound == lines[0].row,
           op != .firstChild, op != .splitChild, !(op == .replace && !text.contains("\n")) {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return
        }
        do {
            guard let (tree, id) = try outline.editing(op, range, text) else { return }
            if (op == .replace || op == .backspace) && protectRemovedParent(at: range.upperBound, in: tree) { return }
            let source = outline.rows[range.lowerBound]
            // A split at column zero keeps the original ID on the following text.
            if (op == .split || op == .newRow), id != source.id, let style = source.style.nextListItem,
               let next = tree.rows.firstIndex(where: { $0.id == id }), tree.rows[next].depth == source.depth {
                try tree.setStyle(style, at: next)
            }
            let motion: RowMotion.Change?
            switch op {
            case .split, .splitChild, .firstChild, .newRow:
                let first = tree.rows[range.lowerBound].id
                motion = .lineBreak(first == outline.rows[range.lowerBound].id ? id : first)
            case .backspace:
                motion = .lineBreak(outline.rows[range.lowerBound].id)
            default:
                motion = nil
            }
            replaceTree(tree, at: Selection(id, offset), name: op == .backspace ? "행 합치기" : "편집",
                        motion: motion)
        } catch {
            presentError(error)
        }
    }

    // AppKit expands the selection to whole words. When we handle the multiline
    // replacement ourselves, AppKit reselects those words using their old length.
    override func insertNewline(_ sender: Any?) {
        finishComposition()
        if isOutlineMode { newRow(sender); return }
        if insertCodeLine() { return }
        let range = selectedRange()
        let line = lines[line(at: range.location)]
        let row = outline.rows[line.row]
        let secondary = range.length == 0 ? selectedRanges.dropFirst() : []
        if range.length == 0, secondary.isEmpty, row.text.isEmpty, row.style.nextListItem != nil {
            changeStyle(.normal, at: line.row)
            return
        }
        if range.length == 0 && range.location == line.start + row.text.utf16.count &&
            (row.id == focusID || (hasChildren(line.row) && !visibility.folded.contains(row.id))) {
            perform(.firstChild, range: line.row...line.row, offset: 0)
        } else {
            replace(range, with: "\n", newline: true)
        }
        // Keep the other selections only when Return inserted a break in place.
        let caret = selectedRange()
        if !secondary.isEmpty, caret.location == range.location + 1 {
            let shifted = secondary.map { value in
                let part = value.rangeValue
                return NSValue(range: NSRange(location: part.location + 1, length: part.length))
            }
            setSelectedRanges([NSValue(range: caret)] + shifted, affinity: .downstream, stillSelecting: false)
        }
    }

    var selectedParts: [NSRange] {
        selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
    }

    // NSTextView accepts programmatic selections between the UTF-16 halves of an emoji.
    // Reject the whole edit before extracting a substring could introduce U+FFFD.
    func validSelection(_ ranges: [NSRange], in source: NSString) -> Bool {
        func boundary(_ index: Int) -> Bool {
            index == source.length || !CFStringIsSurrogateLowCharacter(source.character(at: index))
        }
        var end = 0
        for range in ranges {
            guard range.location >= end, range.length <= source.length - range.location,
                  boundary(range.location), boundary(NSMaxRange(range)) else { return false }
            end = NSMaxRange(range)
        }
        return true
    }

    // A paste inserts once at the first selection. Delete leaves the caret at the last.
    // Build each affected paragraph from the original UTF-16 buffer before changing the tree.
    func editSelections(_ ranges: [NSRange], pasting value: String? = nil, styles: [PastedRow] = []) {
        guard isEditable, composition.pending == nil, let primary = ranges.first, let storage = textStorage,
              validSelection(ranges, in: storage.mutableString), !ranges.contains(where: protect) else { return }
        let first = lines[line(at: primary.location)]
        let literal = styles.isEmpty && lines[line(at: NSMaxRange(primary))].controls.style == .code
        let input = value ?? ""
        let parts = literal ? [input.codeLines[...]] : input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let inserted = parts.joined(separator: "\n")
        if parts.count > 1 && outline.rows[first.row].id == focusID {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return
        }
        var edits: [(rows: ClosedRange<Int>, text: String)] = []
        var deletion = Selection(outline.rows[first.row].id, 0)
        var insertion: Selection?
        var index = 0
        while index < ranges.count {
            var end = lines[line(at: ranges[index].location)]
            var start = end.row
            var cursor = end.start
            var text = ""
            // Between disjoint selections a surviving soft break can be the new
            // boundary of the code row. Later selections still edit that same row.
            func append(_ segment: String, inserting: Bool = false) {
                if start < end.row, end.controls.style == .code,
                   inserting || outline.rows[start].style != .code || (edits.isEmpty && parts.count > 1),
                   let split = segment.firstIndex(of: "\u{2028}") {
                    text += segment[..<split]
                    edits.append((start...(end.row - 1), text))
                    start = end.row
                    text = String(segment[segment.index(after: split)...])
                } else {
                    text += segment
                }
            }
            repeat {
                let range = ranges[index]
                append(sourceText(storage, NSRange(location: cursor, length: range.location - cursor)))
                cursor = NSMaxRange(range)
                end = lines[line(at: cursor)]
                if index == 0 {
                    append(inserted, inserting: true)
                    if literal { insertion = Selection(outline.rows[start].id, text.utf16.count) }
                }
                index += 1
            } while index < ranges.count && lines[line(at: ranges[index].location)].row == end.row
            deletion = Selection(outline.rows[start].id, text.utf16.count)
            let limit = end.start + outline.rows[end.row].text.utf16.count
            append(sourceText(storage, NSRange(location: cursor, length: limit - cursor)))
            if edits.isEmpty && parts.count > 1 && protectFoldedChildren(of: end) { return }
            edits.append((start...end.row, text))
        }
        var suffix = ""
        if parts.count > 1 {
            // Existing whitespace after the caret is body text, never pasted indentation.
            let boundary = primary.location - first.start + inserted.utf16.count
            let text = edits[0].text as NSString
            suffix = text.substring(from: boundary)
            edits[0].text = text.substring(to: boundary)
        }
        do {
            guard let (edited, id) = try outline.replacing(edits, pasting: parts.count > 1, suffix: suffix) else { return }
            let tree = styles.count == parts.count && ranges.count == 1
                ? try applyingPasteStyles(styles, to: edited, at: primary) : edited
            var offset = primary.location - first.start + (parts.last?.utf16.count ?? 0)
            if parts.count > 1 || styles.first?.literal != nil, let row = tree.rows.first(where: { $0.id == id }) {
                offset = row.text.utf16.count - suffix.utf16.count
                assert(offset >= 0)
            }
            let caret = value == nil ? deletion : insertion ?? Selection(id, offset)
            if tree === outline {
                endTypingGroup()
                restore(caret)
                scrollRangeToVisible(selectedRange())
                return
            }
            replaceTree(tree, at: caret, name: value == nil ? "삭제" : "붙여넣기")
        } catch {
            presentError(error)
        }
    }

    // A full paragraph includes its newline. Deleting it must retain the next
    // row's ID, indentation and children, even if the removed row was its parent.
    var selectsWholeParagraphs: Bool {
        guard !hasMarkedText(), composition.pending == nil, selectedRanges.count == 1 else { return false }
        let range = selectedRange()
        guard range.length > 0, range.location == lines[line(at: range.location)].start else { return false }
        return NSMaxRange(range) == lines[line(at: NSMaxRange(range))].start
    }

    private func deleteSelectedRanges() -> Bool {
        if isOutlineMode || selectsWholeParagraphs {
            deleteRows(nil)
            return true
        }
        guard selectedRanges.count > 1 else { return false }
        finishComposition()
        let ranges = selectedParts
        guard ranges.count > 1 else { return false }
        editSelections(ranges)
        return true
    }

    override func deleteToBeginningOfLine(_ sender: Any?) {
        if !deleteSelectedRanges() { super.deleteToBeginningOfLine(sender) }
    }

    override func deleteToEndOfLine(_ sender: Any?) {
        if deleteSelectedRanges() { return }
        let old = outline
        super.deleteToEndOfLine(sender)
        // AppKit can restore the old viewport after joining the last two paragraphs.
        if old !== outline { textLayoutManager?.textViewportLayoutController.layoutViewport() }
    }

    override func delete(_ sender: Any?) {
        if !deleteSelectedRanges() { super.delete(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        if !deleteSelectedRanges() { super.deleteForward(sender) }
    }

    override func deleteBackward(_ sender: Any?) {
        if deleteSelectedRanges() { return }
        if selectedRanges.count > 1 {
            super.deleteBackward(sender)
            return
        }
        let selection = selectedRange()
        let i = line(at: selection.location)
        guard !hasMarkedText(), selection.length == 0, lines[i].start == selection.location else {
            super.deleteBackward(sender)
            return
        }
        let row = lines[i].row
        if outline.rows[row].style == .code && outline.rows[row].text.contains("\u{2028}") {
            unwrapCode(at: row)
            return
        }
        if outline.rows[row].style != .normal {
            changeStyle(.normal, at: row)
            return
        }
        if i > 0 && lines[i].row > lines[i - 1].row + 1 {
            _ = protect(NSRange(location: selection.location - 1, length: 1))
            return
        }
        perform(.backspace, range: row...row, offset: i > 0 ? outline.rows[lines[i - 1].row].text.utf16.count : 0)
    }

    @objc func newRow(_ sender: Any?) {
        finishComposition()
        let line = lines[selectedLines.upperBound]
        if line.controls.focused || (line.controls.parent && !line.controls.collapsed) {
            newChild(sender)
        } else {
            let last = line.controls.collapsed ? branch(line.row).upperBound - 1 : line.row
            perform(.newRow, range: line.row...last, offset: 0)
        }
    }

    @objc func newChild(_ sender: Any?) {
        finishComposition()
        let row = lines[selectedLines.upperBound].row
        perform(.firstChild, range: row...row, offset: 0)
    }
}
