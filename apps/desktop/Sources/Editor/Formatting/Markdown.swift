import AppKit

extension RowStyle {
    var nextListItem: RowStyle? {
        switch self {
        case .numbered: .numbered
        case .checked, .unchecked: .unchecked
        default: nil
        }
    }
}

extension OutlineEditor {
    func markdownTrigger(in input: Any, replacing range: NSRange) -> Int? {
        let value = (input as? String) ?? (input as? NSAttributedString)?.string
        guard value == " " || value == "`",
              composition.depth == 0, composition.pending == nil, !hasMarkedText(),
              isEditable, !isOutlineMode, selectedRanges.count == 1 else { return nil }
        let caret = selectedRange()
        guard caret.length == 0, range.location == NSNotFound || range == caret,
              lines[line(at: caret.location)].controls.style != .code else { return nil }
        return caret.location
    }

    func applyMarkdown(at trigger: Int) {
        let caret = selectedRange()
        guard composition.pending == nil, !hasMarkedText(), caret.length == 0,
              caret.location > trigger, caret.location - trigger == 1 else { return }
        let line = lines[line(at: trigger)]
        let text = outline.rows[line.row].text
        let length = caret.location - line.start
        guard (2...7).contains(length),
              let prefix = Range(NSRange(location: 0, length: length), in: text) else { return }
        let style: RowStyle
        switch text[prefix] {
        case "```": style = .code
        case "# ": style = .heading1
        case "## ": style = .heading2
        case "### ": style = .heading3
        case "#### ": style = .heading4
        case "##### ": style = .heading5
        case "###### ": style = .heading6
        case "> ": style = .quote
        case "1. ": style = .numbered
        case "[] ", "[ ] ": style = .unchecked
        case "[x] ", "[X] ": style = .checked
        case "- ", "* ", "+ ": style = .normal
        default: return
        }
        changeStyle(style, at: line.row, removing: prefix)
    }

    func changeStyle(_ style: RowStyle, at row: Int, removing prefix: Range<String.Index>? = nil,
                     scrollToCaret: Bool = true) {
        guard canEditVisibleRows, composition.pending == nil, !hasMarkedText() else { return }
        do {
            let tree = try outline.copying()
            let original = outline.rows[row]
            if let prefix {
                assert(prefix.lowerBound == original.text.startIndex)
                try tree.setText(String(original.text[prefix.upperBound...]), at: row)
            }
            try tree.setStyle(style, at: row)
            let caret = prefix == nil ? selection() : Selection(original.id, 0)
            replaceTree(tree, at: caret, name: "행 서식", scrollToCaret: scrollToCaret, contentRow: row)
        } catch {
            presentError(error)
        }
    }

    func toggleTask(at row: Int) {
        switch outline.rows[row].style {
        case .checked: changeStyle(.unchecked, at: row, scrollToCaret: false)
        case .unchecked: changeStyle(.checked, at: row, scrollToCaret: false)
        default: break
        }
    }
}
