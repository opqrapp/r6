import AppKit

extension OutlineEditor {
    struct Composition {
        fileprivate(set) var pending: (line: Line, lastRow: Int, suffix: Int, before: Selection, typing: Bool, affected: NSRange)?
        fileprivate(set) var depth = 0
    }

    // The IME can temporarily replace several rows before the outline commits the edit.
    func displayLine(at offset: Int) -> Int {
        guard let pending = composition.pending, offset > pending.line.start, let length = textStorage?.length,
              let last = lines.last else { return line(at: offset) }
        if offset <= length - pending.suffix { return line(at: pending.line.start) }
        let originalLength = last.start + outline.rows[last.row].text.utf16.count
        return line(at: originalLength - (length - offset))
    }

    // A split in a parent inserts its later parts after its children. Keep the live
    // position as a stable row ID, a part number and a UTF-16 column until commit.
    private typealias InputPoint = (id: UInt64, part: Int, column: Int)
    private typealias InputRange = (first: InputPoint, last: InputPoint?)

    private func inputRange(_ range: NSRange, in storage: NSTextStorage) -> InputRange {
        let first = inputPoint(at: range.location, in: storage)
        let last = range.length == 0 ? nil : inputPoint(at: NSMaxRange(range), in: storage)
        return (first, last)
    }

    private func inputPoint(at position: Int, in storage: NSTextStorage) -> InputPoint {
        let line = lines[displayLine(at: position)]
        let id = outline.rows[line.row].id
        if let pending = composition.pending, position > storage.length - pending.suffix, let last = lines.last {
            let length = last.start + outline.rows[last.row].text.utf16.count
            return (id, 0, length - (storage.length - position) - line.start)
        }
        let prefix = storage.mutableString.substring(with: NSRange(location: line.start, length: position - line.start))
        if line.controls.style == .code, composition.pending?.lastRow == line.row {
            return (id, 0, prefix.codeLines.utf16.count)
        }
        let parts = prefix.split(omittingEmptySubsequences: false) {
            $0.isNewline && !(line.controls.style == .code && $0 == "\u{2028}")
        }
        return (id, parts.count - 1, parts.last?.utf16.count ?? 0)
    }

    private func resolve(_ range: InputRange, in tree: Outline) -> Selection? {
        guard let first = rowID(for: range.first, in: tree) else { return nil }
        guard let end = range.last else { return Selection(first, range.first.column) }
        guard let last = rowID(for: end, in: tree) else { return nil }
        return Selection(first, range.first.column, through: last, end: end.column)
    }

    private func rowID(for point: InputPoint, in tree: Outline) -> UInt64? {
        guard let first = tree.rows.firstIndex(where: { $0.id == point.id }) else { return nil }
        let depth = tree.rows[first].depth
        let siblings = tree.rows[first...].lazy.prefix { $0.depth >= depth }.filter { $0.depth == depth }
        let row = siblings.dropFirst(point.part).first
        guard let row, point.column >= 0, point.column <= row.text.utf16.count else { return nil }
        return row.id
    }

    private func commitRange(_ range: NSRange, in storage: NSTextStorage) -> NSRange? {
        let target = inputRange(range, in: storage)
        let selected = inputRange(selectedRange(), in: storage)
        let original = storage.mutableString.substring(with: range)
        unmarkText()
        guard !hasMarkedText(), composition.pending == nil,
              let mapped = resolve(target, in: outline),
              let left = lines.first(where: { outline.rows[$0.row].id == mapped.first }),
              let right = lines.first(where: { outline.rows[$0.row].id == mapped.last }) else { return nil }
        // unmarkText moves to the end of the mark. A redirected edit starts with the original selection.
        if let cursor = resolve(selected, in: outline) { restore(cursor) }
        let start = left.start + mapped.start
        let end = right.start + mapped.end
        // A parent split may have moved one end past the other or inserted intervening rows.
        let expected = left.controls.style == .code && left.row == right.row
            ? original.codeLines : original.codeLines.plainLines
        guard end <= storage.length, end - start == expected.utf16.count else { return nil }
        let result = NSRange(location: start, length: end - start)
        guard storage.mutableString.substring(with: result).utf8.elementsEqual(expected.utf8) else { return nil }
        return result
    }

    // A contextual action can target a character after a multiline mark.
    func finishComposition(mapping range: NSRange) -> NSRange? {
        guard hasMarkedText() || composition.pending != nil else { return range }
        guard let storage = textStorage else { return nil }
        defer { inputContext?.discardMarkedText() }
        return commitRange(range, in: storage)
    }

    private func replacementRangeForInput(_ range: NSRange) -> NSRange? {
        guard !isOutlineMode else { return nil }
        var target = range
        if composition.depth == 0, range.location != NSNotFound, let pending = composition.pending, hasMarkedText(), let storage = textStorage {
            guard (0...storage.length).contains(range.location),
                  (0...(storage.length - range.location)).contains(range.length) else { return nil }
            if range.location < pending.line.start || NSMaxRange(range) > storage.length - pending.suffix {
                guard let mapped = commitRange(range, in: storage) else { return nil }
                target = mapped
            }
        }
        return target
    }

    // AppKit can send nested input callbacks. Commit only after the outer change returns.
    private func withInput(_ change: () -> Void) {
        composition.depth += 1
        change()
        composition.depth -= 1
        commitInput()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard let replacementRange = replacementRangeForInput(replacementRange) else { return }
        withInput {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let trigger = markdownTrigger(in: string, replacing: replacementRange)
        guard let replacementRange = replacementRangeForInput(replacementRange) else { return }
        withInput { super.insertText(string, replacementRange: replacementRange) }
        // Commit the literal trigger first so Undo can restore the entire shortcut.
        if let trigger { applyMarkdown(at: trigger) }
    }

    override func unmarkText() {
        // AppKit may remove then reinsert marked text while unmarking it.
        withInput { super.unmarkText() }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        guard composition.pending != nil, composition.depth == 0, hasMarkedText() else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
            return
        }
        // AppKit unmarks inside this call. Keep its original UTF-16 offsets valid
        // until it has applied the selection, then map CRLF to the saved LF.
        withInput { super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag) }
    }

    func finishComposition() {
        if hasMarkedText() {
            unmarkText()
            inputContext?.discardMarkedText()
        }
        commitInput()
    }

    override func didChangeText() {
        selectionHistory.removeAll()
        super.didChangeText()
        if let last = lines.last, textStorage?.mutableString.hasSuffix("\n") == true {
            useTypingStyle(of: last)
        }
        if composition.pending != nil { window?.invalidateCursorRects(for: self) }
        commitInput()
    }

    func sourceText(_ storage: NSTextStorage, _ range: NSRange) -> String {
        workspace?.source(storage, range: range) ?? storage.mutableString.substring(with: range)
    }

    private func commitInput() {
        guard composition.depth == 0, !hasMarkedText(), let (line, lastRow, suffix, before, typing, affected) = composition.pending,
              let storage = textStorage else { return }
        // The unchanged suffix bounds the edit even when the input method commits multiple lines.
        let end = storage.length - suffix
        guard end >= line.start, end <= storage.length else {
            composition.pending = nil
            present(outline, at: before)
            return
        }
        let text = sourceText(storage, NSRange(location: line.start, length: end - line.start))
        let code = line.controls.style == .code && line.row == lastRow
        if code, text.contains(where: { $0.isNewline && $0 != "\u{2028}" }) {
            // Marked text may contain raw CRLFs. Restore the caret after normalizing them.
            let selected = inputRange(selectedRange(), in: storage)
            composition.pending = nil
            changeText(text.codeLines, at: line.row, before: before)
            present(outline, at: resolve(selected, in: outline) ?? before)
            return
        }
        if lastRow == line.row && (code || !text.contains(where: \.isNewline)) {
            composition.pending = nil
            changeText(text, at: line.row, before: before, typing: typing)
            highlighting.committed(line, in: self)
            if lines.last?.start == storage.length {
                repairTrailingBlank()
            } else if suffix == 0, !typing || before.start == 0,
                      visibleRect.maxY >= bounds.maxY - textContainerInset.height {
                // Measure the final paragraph before AppKit sizes the scroll view. A stale
                // height can hide the caret while wrapping or toggling the scrollbar.
                textLayoutManager?.textViewportLayoutController.layoutViewport()
            }
        } else {
            let selected = inputRange(selectedRange(), in: storage)
            composition.pending = nil
            // A marked replacement can span a row boundary. Keep the code outside
            // the original range intact, just as for a direct replacement.
            if line.row != lastRow {
                let last = lines[self.line(at: NSMaxRange(affected))]
                let tail = last.start + outline.rows[lastRow].text.utf16.count - NSMaxRange(affected)
                let start = affected.location - line.start
                let body = text as NSString
                let stop = body.length - tail
                guard start <= stop, validSelection([NSRange(location: start, length: stop - start)], in: body) else {
                    present(outline, at: before)
                    return
                }
                let value = body.substring(with: NSRange(location: start, length: stop - start))
                if NSMaxRange(affected) == last.start, value.last?.isNewline == true {
                    if !replaceParagraphs(from: line.row, before: lastRow, prefix: body.substring(to: start),
                                          value: value, original: before) {
                        present(outline, at: before)
                    }
                    return
                }
                if outline.rows[lastRow].style == .code {
                    if !replaceEndingInCode(from: line.row, through: lastRow, prefix: body.substring(to: start),
                                            value: value, suffix: body.substring(from: stop), before: before) {
                        present(outline, at: before)
                    }
                    return
                }
            }
            let parts = text.split(omittingEmptySubsequences: false) {
                $0.isNewline && !(line.controls.style == .code && $0 == "\u{2028}")
            }
            if outline.rows[line.row...lastRow].elementsEqual(parts, by: { $0.text.utf8.elementsEqual($1.utf8) }) {
                // The composition ended without changing the tree. Keep its final caret, not the old selection.
                present(outline, at: resolve(selected, in: outline) ?? before)
                return
            }
            do {
                guard outline.rows[line.row].id != focusID,
                      let (tree, id) = try outline.editing(.replace, line.row...lastRow, parts.joined(separator: "\n")) else {
                    present(outline, at: before)
                    return
                }
                let caret = resolve(selected, in: tree) ?? Selection(id, parts.last?.utf16.count ?? 0)
                replaceTree(tree, at: caret, name: "입력", original: before)
            } catch {
                present(outline, at: before)
                presentError(error)
            }
        }
    }

    override func shouldChangeText(in affected: NSRange, replacementString value: String?) -> Bool {
        guard !isOutlineMode else { return false }
        rowDrag = nil
        stopMotion()
        guard let value else { return super.shouldChangeText(in: affected, replacementString: value) }
        // Marked text can already have shifted the start of the following line.
        guard let storage = textStorage, (0...storage.length).contains(affected.location),
              (0...(storage.length - affected.location)).contains(affected.length) else { return false }
        let encoded: String
        do { encoded = try workspace?.literal(value) ?? value }
        catch { warn(error.localizedDescription); return false }
        let crossesLine = storage.mutableString.rangeOfCharacter(from: .newlines, range: affected).location != NSNotFound
        let insertsLine = value.contains(where: { $0.isNewline })
        if crossesLine || insertsLine {
            if let pending = composition.pending {
                // AppKit may remove and reinsert newlines inside the mark while unmarking it.
                if affected.location < pending.line.start || NSMaxRange(affected) > storage.length - pending.suffix {
                    guard composition.depth == 0, let target = commitRange(affected, in: storage) else { return false }
                    inputContext?.discardMarkedText()
                    replace(target, with: encoded)
                    return false
                }
            } else if hasMarkedText() || (composition.depth > 0 && affected != selectedRange()) {
                // Let TextKit adjust a selection outside the replacement before rebuilding the tree.
                guard !protect(affected) else { return false }
            } else {
                replace(affected, with: encoded)
                return false
            }
        }
        guard super.shouldChangeText(in: affected, replacementString: value) else { return false }
        if composition.pending == nil {
            let typing = composition.depth > 0 && affected.length == 0 && affected == selectedRange() && value.count == 1
            let first = lines[line(at: affected.location)]
            let last = crossesLine ? lines[line(at: NSMaxRange(affected))] : first
            let suffix = storage.length - last.start - outline.rows[last.row].text.utf16.count
            composition.pending = (first, last.row, suffix, selection(), typing, affected)
        }
        if let pending = composition.pending { useTypingStyle(of: pending.line) }
        return true
    }
}
