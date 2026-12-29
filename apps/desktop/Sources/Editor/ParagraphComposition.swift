import AppKit

extension OutlineEditor {
    // AppKit may delete beyond the original mark or redirect input to a different
    // range. Only use the original boundaries if they still match the final text.
    func commitParagraphInput(_ text: String, from first: Line, affected: NSRange, before: Selection) -> Bool {
        let last = lines[line(at: NSMaxRange(affected))]
        let code = last.controls.style == .code
        guard code || NSMaxRange(affected) == last.start else { return false }
        // Preserve soft breaks in the original code prefix. The marked region
        // itself may contain CRLF, so never slice it at a stale UTF-16 offset.
        let head = outline.rows[first.row].text as NSString
        let tail = outline.rows[last.row].text
        var remaining = text[...]
        if first.controls.style == .code {
            for character in head.substring(to: affected.location - first.start) {
                guard remaining.first == character else { break }
                remaining.removeFirst()
            }
        }
        let prefix = String(text[..<remaining.startIndex])
        let ending = (tail as NSString).substring(from: NSMaxRange(affected) - last.start)
        for character in ending.reversed() {
            guard remaining.last == character else { break }
            remaining.removeLast()
        }
        let suffix = String(text[remaining.endIndex...])
        let value = String(remaining)
        let paragraph = NSMaxRange(affected) == last.start && value.last?.isNewline == true
            && suffix.utf8.elementsEqual(tail.utf8)
        guard paragraph || code else { return false }

        let selection = normalizedSelection(in: text as NSString, from: first.start)
        let committed: Bool
        if paragraph {
            committed = replaceParagraphs(from: first.row, before: last.row, prefix: prefix,
                                          value: value, original: before)
        } else {
            let range = NSRange(location: affected.location - first.start, length: affected.length)
            committed = replaceEndingInCode(from: first.row, through: last.row, prefix: prefix,
                                            value: value, suffix: suffix, replacing: range, before: before)
        }
        if committed {
            setSelectedRange(selection)
            scrollRangeToVisible(selection)
        } else {
            present(outline, at: before)
        }
        return true
    }

    // A command may move the selection before unmarking. Keep that position
    // when the outline converts each CRLF in the edited span to one break.
    private func normalizedSelection(in body: NSString, from start: Int) -> NSRange {
        func offset(_ position: Int) -> Int {
            guard position > start else { return position }
            let length = min(position - start, body.length)
            return position - length + body.substring(to: length).codeLines.utf16.count
        }
        let range = selectedRange()
        let first = offset(range.location)
        return NSRange(location: first, length: offset(NSMaxRange(range)) - first)
    }
}
