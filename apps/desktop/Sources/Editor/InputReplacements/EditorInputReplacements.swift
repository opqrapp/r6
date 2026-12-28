import AppKit

extension OutlineEditor {
    struct InputShortcut {
        let start: Int
        let text: String
    }

    // Capture eligibility before AppKit clears the mark or consumes a selection.
    func inputShortcut(in input: Any, replacing range: NSRange) -> InputShortcut? {
        guard let value = (input as? String) ?? (input as? NSAttributedString)?.string,
              value == " " || value == "`" || (AppSettings.inputReplacements.enabled && value.count == 1),
              canFollow, isEditable, !isOutlineMode, selectedRanges.count == 1 else { return nil }
        let caret = selectedRange()
        guard caret.length == 0, range.location == NSNotFound || range == caret,
              lines[line(at: caret.location)].controls.style != .code else { return nil }
        return InputShortcut(start: caret.location, text: value)
    }

    func applyShortcut(_ shortcut: InputShortcut) {
        let caret = selectedRange()
        guard canFollow, isEditable, !isOutlineMode, selectedRanges.count == 1, caret.length == 0,
              caret.location > shortcut.start, caret.location - shortcut.start == shortcut.text.utf16.count,
              let last = shortcut.text.first, !last.isNewline else { return }
        let line = lines[line(at: shortcut.start)]
        let row = outline.rows[line.row]
        let end = caret.location - line.start
        // Leave the opening backticks available for the code block shortcut.
        if last == " " || (last == "`" && end <= 3 && row.text.prefix(end).allSatisfy({ $0 == "`" })) {
            applyMarkdown(at: shortcut.start)
            return
        }
        guard row.style != .code,
              let (range, result) = AppSettings.inputReplacements.match(in: row.text, endingAt: end, typed: last),
              !row.runs.contains(where: { $0.style.marks & InlineStyle.code != 0 && NSIntersectionRange($0.range, range).length > 0 })
        else { return }

        let text = (row.text as NSString).replacingCharacters(in: range, with: result)
        let replaced = NSRange(location: range.location, length: result.utf16.count)
        changeText(text, at: line.row, before: selection(), restore: Selection(row.id, NSMaxRange(replaced)),
                   replacing: range)
        guard outline.rows[line.row].text.utf8.elementsEqual(text.utf8) else { return }
        pendingReplacement = (row, end, replaced)
    }

    func restoreInputReplacement() -> Bool {
        guard let (original, end, range) = pendingReplacement else { return false }
        pendingReplacement = nil
        guard canFollow, isEditable, !isOutlineMode, selectedRanges.count == 1 else { return false }
        let caret = selectedRange()
        let line = lines[line(at: caret.location)]
        guard caret.length == 0, caret.location - line.start == NSMaxRange(range),
              outline.rows[line.row].id == original.id else { return false }
        changeText(original.text, at: line.row, before: selection(), restore: Selection(original.id, end),
                   replacing: range, restoringRuns: original.runs)
        return true
    }
}
