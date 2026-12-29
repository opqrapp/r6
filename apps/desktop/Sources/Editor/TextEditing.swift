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

    func warnMoveOutsideFocus() {
        warn("집중한 가지 밖으로 옮기려면 먼저 ‘\(DesktopCommand.focusOut.current.toolTip)’ 명령을 실행하세요.")
    }

    func replace(_ range: NSRange, with value: String, newline: Bool = false) {
        guard canEditVisibleRows, !protect(range) else { return }
        let a = lines[line(at: range.location)]
        let b = lines[line(at: NSMaxRange(range))]
        if a.row != b.row, range.length == 1, value.isEmpty, deleteBlank(before: b.row) { return }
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
        if a.row != b.row, end == 0, replacement.hasSuffix("\n") {
            _ = replaceParagraphs(from: a.row, before: b.row, prefix: String(first.text[left]), value: replacement)
            return
        }
        if a.row != b.row && last.style == .code {
            _ = replaceEndingInCode(from: a.row, through: b.row, prefix: String(first.text[left]),
                                    value: replacement, suffix: String(last.text[right]),
                                    replacing: NSRange(location: start, length: range.length))
            return
        }
        let offset = (inserted.count > 1 ? 0 : start) + (inserted.last?.utf16.count ?? 0)
        let text = first.text[left] + replacement + last.text[right]
        let split = newline && a.row == b.row && !inCode
        let child = start > 0 && a.controls.parent && !a.controls.collapsed
        let op: Edit = split ? (child ? .splitChild : .split) : .replace
        perform(op, range: a.row...b.row, text: String(text), offset: offset,
                replacing: NSRange(location: start, length: range.length))
    }

    // Keep the separator, the next row's identity and its entire subtree.
    // A single code paragraph still owns all line breaks inside its body.
    func replaceParagraphs(from first: Int, before next: Int, prefix: String, value: String,
                           original: Selection? = nil) -> Bool {
        guard canEditVisibleRows else { return false }
        assert(first < next && value.last?.isNewline == true)
        let rows = first...(next - 1)
        guard !protectCompletedRows(in: rows) else { return false }
        let code = next == first + 1 && outline.rows[first].style == .code
        let body = String(value.dropLast()).codeLines
        let text = prefix + (code ? body : body.plainLines)
        let caret = Selection(outline.rows[next].id, 0)
        do {
            if let (tree, _) = try outline.editing(.replaceParagraphs, rows, text) {
                replaceTree(tree, at: caret, name: "편집", original: original)
                return true
            }
            let existing = outline.rows[rows].map(\.text).joined(separator: "\n")
            guard existing.utf8.elementsEqual(text.utf8) else { return false }
            present(outline, at: caret)
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    private func perform(_ op: Edit, range: ClosedRange<Int>, text: String = "", offset: Int,
                         replacing selection: NSRange? = nil) {
        guard canEditVisibleRows else { return }
        if op == .deleteRows, protectCompletedRows(in: range) { return }
        if focusID != nil, range.lowerBound == lines[0].row,
           op != .firstChild, op != .splitChild, !(op == .replace && !text.contains("\n")) {
            warnMoveOutsideFocus()
            return
        }
        do {
            guard let (tree, id) = try outline.editing(op, range, text, replacing: selection) else { return }
            if (op == .replace || op == .backspace) && protectRemovedParent(at: range.upperBound, in: tree) { return }
            let source = outline.rows[range.lowerBound]
            // A split at column zero keeps the original ID on the following text.
            if (op == .split || op == .newRow), id != source.id, let style = source.style.nextListItem,
               let next = tree.rows.index(ofID: id), tree.rows[next].depth == source.depth {
                try tree.setStyle(style, at: next)
            }
            let motion: RowMotion.Change?
            switch op {
            case .split, .splitChild, .firstChild, .newRow:
                let first = tree.rows[range.lowerBound].id
                motion = .lineBreak(first == outline.rows[range.lowerBound].id ? id : first)
            case .backspace, .deleteRows:
                motion = .lineBreak(outline.rows[range.lowerBound].id)
            default:
                motion = nil
            }
            let singleRow = op == .replace && range.lowerBound == range.upperBound && tree.rows.count == outline.rows.count
            replaceTree(tree, at: Selection(id, offset), name: op == .backspace ? "행 합치기" : "편집",
                        motion: motion, contentRow: singleRow ? range.lowerBound : nil)
        } catch {
            presentError(error)
        }
    }

    // AppKit expands the selection to whole words. When we handle the multiline
    // replacement ourselves, AppKit reselects those words using their old length.
    override func insertNewline(_ sender: Any?) {
        guard !completionScopeIsEmpty else { return }
        if rowRequests.pick() { return }
        if performPageCommand() { return }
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
        shiftSecondarySelections(secondary, after: range.location, by: 1)
    }

    // Keep the other selections only when the edit moved the caret by the expected amount.
    func shiftSecondarySelections(_ secondary: ArraySlice<NSValue>, after position: Int, by length: Int) {
        let caret = selectedRange()
        if !secondary.isEmpty, caret.location == position + length {
            let shifted = secondary.map { value in
                let part = value.rangeValue
                return NSValue(range: NSRange(location: part.location + length, length: part.length))
            }
            setSelectedRanges([NSValue(range: caret)] + shifted, affinity: .downstream, stillSelecting: false)
        }
    }

    // Joining from a blank leaf removes that paragraph, preserving the following
    // block's identity and depth even if the blank ends a different branch.
    private func deleteBlank(before row: Int) -> Bool {
        assert(row > 0)
        let previous = outline.rows.index(before: row)
        let blank = outline.rows[previous]
        guard blank.style == .normal, blank.text.isEmpty, blank.id != focusID, !hasChildren(previous) else { return false }
        let next = outline.rows[row]
        guard next.style != .normal || !next.text.isEmpty || hasChildren(row) else { return false }
        perform(.deleteRows, range: previous...previous, offset: 0)
        return true
    }

    // A full paragraph includes its newline. Deleting it must retain the next
    // row's ID, indentation and children, even if the removed row was its parent.
    var selectsWholeParagraphs: Bool {
        guard !hasMarkedText(), composition.pending == nil else { return false }
        return selectedRanges.allSatisfy { value in
            let range = value.rangeValue
            guard range.length > 0, range.location == lines[line(at: range.location)].start else { return false }
            return NSMaxRange(range) == lines[line(at: NSMaxRange(range))].start
        }
    }

    private func deleteSelectedRanges() -> Bool {
        if completionScopeIsEmpty { return true }
        if isOutlineMode || selectsWholeParagraphs {
            if !isOutlineMode, selectedRanges.count > 1, selectedParts.contains(where: protect) { return true }
            deleteRows(nil)
            return true
        }
        guard selectedRanges.count > 1 else { return false }
        finishComposition()
        let ranges = selectedParts
        guard ranges.count > 1 else { return false }
        if deleteThroughLastBody() { return true }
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
        if deleteSelectedRanges() { return }
        let length = textStorage?.length
        super.deleteForward(sender)
        // Deleting a character can rewrap the last paragraphs without moving the selection.
        if length != textStorage?.length, composition.pending == nil {
            layoutSubtreeIfNeeded()
            scrollRangeToVisible(selectedRange())
        }
    }

    override func deleteBackward(_ sender: Any?) {
        if restoreInputReplacement() { return }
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
        if i == 0, row > 0, protectCompletedRows(in: (row - 1)...(row - 1)) { return }
        if i > 0, deleteBlank(before: row) { return }
        perform(.backspace, range: row...row, offset: i > 0 ? outline.rows[lines[i - 1].row].text.utf16.count : 0)
    }

    @objc func newRow(_ sender: Any?) {
        finishComposition()
        guard canEditVisibleRows else { return }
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
        guard canEditVisibleRows else { return }
        let row = lines[selectedLines.upperBound].row
        perform(.firstChild, range: row...row, offset: 0)
    }
}
