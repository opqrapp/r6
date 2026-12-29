import AppKit

extension OutlineEditor {
    func dismissInputCommands() {
        pageCommand = nil
        rowRequests.close()
    }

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
        // Replacement reuses the selected rows at their original depths. Only
        // additional parts become siblings after the last reused row's children.
        let part = parts.count - 1
        let last = composition.pending?.lastRow ?? line.row
        let reused = min(part, max(0, last - line.row))
        return (outline.rows[line.row + reused].id, part - reused, parts.last?.utf16.count ?? 0)
    }

    private func resolve(_ range: InputRange, in tree: Outline) -> Selection? {
        guard let first = rowID(for: range.first, in: tree) else { return nil }
        guard let end = range.last else { return Selection(first, range.first.column) }
        guard let last = rowID(for: end, in: tree) else { return nil }
        return Selection(first, range.first.column, through: last, end: end.column)
    }

    private func rowID(for point: InputPoint, in tree: Outline) -> UInt64? {
        guard let first = tree.rows.index(ofID: point.id) else { return nil }
        let depth = tree.rows[first].depth
        var index = first
        for _ in 0..<point.part {
            index = tree.rows.boundary(from: index + 1, depth: depth)
            guard index < tree.rows.count, tree.rows[index].depth == depth else { return nil }
        }
        let row = tree.rows[index]
        guard point.column >= 0, point.column <= row.text.utf16.count else { return nil }
        return row.id
    }

    private func commitRange(_ range: NSRange, in storage: NSTextStorage) -> NSRange? {
        let target = inputRange(range, in: storage)
        let selected = inputRange(selectedRange(), in: storage)
        let original = storage.mutableString.substring(with: range)
        unmarkText()
        guard !hasMarkedText(), composition.pending == nil,
              let mapped = resolve(target, in: outline),
              let first = visibleIndex(ofID: mapped.first), let last = visibleIndex(ofID: mapped.last) else { return nil }
        let left = lines[first], right = lines[last]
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
        guard canEditVisibleRows, !isOutlineMode else { return nil }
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
        pendingReplacement = nil
        clearImageControls()
        cancelImagePaste("새 입력으로 이미지 붙여넣기를 취소했습니다.")
        composition.depth += 1
        change()
        composition.depth -= 1
        commitInput()
        invalidatePeerOverlays()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard let replacementRange = replacementRangeForInput(replacementRange) else { return }
        pageCommand = nil
        rowRequests.suspend()
        withInput {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let shortcut = inputShortcut(in: string, replacing: replacementRange)
        let slash = pageCommandStart(in: string, replacing: replacementRange)
        let mention = rowRequests.start(in: self, input: string, replacing: replacementRange)
        guard let replacementRange = replacementRangeForInput(replacementRange) else { return }
        withInput { super.insertText(string, replacementRange: replacementRange) }
        if let slash { updatePageCommand(at: slash) }
        if let mention { rowRequests.open(in: self, at: mention) }
        // Commit the literal trigger first so Undo can restore the entire shortcut.
        if let shortcut { applyShortcut(shortcut) }
    }

    override func unmarkText() {
        // AppKit may remove then reinsert marked text while unmarking it.
        withInput { super.unmarkText() }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        if let link = webLinkPreview, composition.depth == 0, composition.pending == nil,
           ranges.count != 1 || ranges.first?.rangeValue != link.caret {
            clearWebLinkPreview()
        }
        if pendingReplacement != nil, ranges != selectedRanges { pendingReplacement = nil }
        if isPreparingImagePaste, ranges != selectedRanges {
            cancelImagePaste("선택이 바뀌어 이미지 붙여넣기를 취소했습니다.")
        }
        if (pageCommand != nil || rowRequests.isOpen), composition.depth == 0,
           composition.pending == nil, ranges != selectedRanges {
            dismissInputCommands()
        }
        guard composition.pending != nil, composition.depth == 0, hasMarkedText() else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
            invalidatePeerOverlays()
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
        defer {
            if paragraphFonts !== AppSettings.paragraphFonts { refreshFonts() }
        }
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
        let track = tracksReplacement || !outline.rows[line.row].runs.isEmpty
        let range = track ? NSRange(location: affected.location - line.start, length: affected.length) : nil
        if code, text.contains(where: { $0.isNewline && $0 != "\u{2028}" }) {
            // Marked text may contain raw CRLFs. Restore the caret after normalizing them.
            let selected = inputRange(selectedRange(), in: storage)
            composition.pending = nil
            changeText(text.codeLines, at: line.row, before: before, replacing: range)
            present(outline, at: resolve(selected, in: outline) ?? before)
            return
        }
        if lastRow == line.row && (code || !text.contains(where: \.isNewline)) {
            composition.pending = nil
            // Backspacing a suffix can leave a partial address without starting an Undo group.
            let deleting = affected.length > 0 && before.start == before.end
                && end - line.start == outline.rows[line.row].text.utf16.count - affected.length
            changeText(text, at: line.row, before: before, typing: typing, replacing: range,
                       deletingAt: deleting ? affected.location - line.start : nil)
            if let pageCommand { updatePageCommand(at: pageCommand.start) }
            rowRequests.update()
            highlighting.committed(line, in: self)
            commentHighlights.committed(line, in: self)
            if suffix == 0, text.isEmpty, selectedRange() == NSRange(location: storage.length, length: 0) {
                // Clearing the last wrapped paragraph can invalidate TextKit's
                // height estimate after undo. Lay it out before revealing the caret.
                finishLayout(scrollToCaret: true)
            } else if lines.last?.start == storage.length {
                repairTrailingBlank()
            } else if suffix == 0, !typing || before.start == 0,
                      visibleRect.maxY >= textBottom {
                // A stale height can hide the caret while wrapping or toggling the scrollbar.
                textLayoutManager?.textViewportLayoutController.layoutViewport()
            }
            // In-place typing can wrap or unwrap without going through finishLayout.
            needsLayout = true
        } else {
            let selected = inputRange(selectedRange(), in: storage)
            composition.pending = nil
            if line.row != lastRow,
               commitParagraphInput(text, from: line, affected: affected, before: before) { return }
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
        guard canEditVisibleRows, !isOutlineMode else { return false }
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
                let secondary = selectedRange().length == 0 ? selectedRanges.dropFirst() : []
                let length = storage.length
                replace(affected, with: encoded)
                // Rebuilding the tree bypasses TextKit's adjustment of later selections.
                if let next = secondary.first, NSMaxRange(affected) <= next.rangeValue.location {
                    let delta = storage.length - length
                    if delta == encoded.codeLines.utf16.count - affected.length {
                        shiftSecondarySelections(secondary, after: NSMaxRange(affected), by: delta)
                    }
                }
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
