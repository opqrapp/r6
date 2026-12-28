import Foundation

extension OutlineEditor {
    // Save only the boundaries, so attachment tokens always come from the destination workspace.
    struct CopiedRow: Equatable {
        let style: RowStyle
        let language: String?
        let sourceDepth: Int
        let depth: Int
        let breaks: Int
        let isSeparator: Bool
        let isEmpty: Bool
        let runs: [InlineRun]
        let length: Int

        init() {
            isSeparator = true
            isEmpty = true
            style = .normal
            language = nil
            sourceDepth = 0
            depth = 0
            breaks = 0
            runs = []
            length = 0
        }

        init(_ row: Row, base: Int) {
            isSeparator = false
            isEmpty = row.text.isEmpty
            style = row.style
            language = row.language
            sourceDepth = row.depth
            depth = row.depth - base
            runs = row.runs
            length = row.text.utf16.count
            breaks = row.style == .code ? row.text.unicodeScalars.count(where: { $0 == "\u{2028}" }) : 0
        }
    }

    struct PastedRow {
        let style: RowStyle
        let language: String?
        let literal: String?
        var runs: [InlineRun] = []

        @MainActor func apply(to tree: Outline, at index: Int) throws {
            try tree.setStyle(style, at: index)
            if style == .code { try tree.setLanguage(language, at: index) }
            if let literal { try tree.setText(literal, at: index) }
            try tree.setRuns(runs, at: index)
        }
    }

    // Keep leading whitespace and code breaks out of the indentation parser.
    // Ordinary text can go through unchanged, including identical replacements.
    func rowPaste(_ text: String, copied: [CopiedRow]) -> (text: String, rows: [PastedRow], beforeRow: Bool) {
        let plain = (text, [PastedRow](), false)
        guard let tail = copied.last else { return plain }
        var beforeRow = tail.isSeparator
        if !isOutlineMode {
            let range = selectedRange()
            let last = lines[line(at: NSMaxRange(range))]
            guard range.location == lines[line(at: range.location)].start else { return plain }
            // A final empty row also represents the preceding paragraph's newline.
            // Keep it as a body when pasting into a blank or replacing the final blank.
            if copied.count > 1, tail.isEmpty, NSMaxRange(range) == last.start,
               last.start != textStorage?.length, range.length > 0 || !outline.rows[last.row].text.isEmpty {
                beforeRow = true
            }
            beforeRow = beforeRow && ((range.length == 0 && selectedRanges.count == 1) || canReplaceParagraphs)
            if selectedRanges.count > 1 && !beforeRow {
                // Only the first body takes the copied rows. Joining other
                // paragraphs would also change where their styles belong.
                guard range.length > 0, last.controls.style != .code, selectedRanges.allSatisfy({
                    let part = $0.rangeValue
                    return line(at: part.location) == line(at: NSMaxRange(part))
                }) else { return plain }
            }
            guard beforeRow || NSMaxRange(range) == last.start + outline.rows[last.row].text.utf16.count else { return plain }
        }
        var remaining = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
        var hierarchy: [String] = []
        var rows: [PastedRow] = []
        for row in copied {
            guard row.breaks < remaining.count, let line = remaining.first else { return plain }
            let prefix = String(repeating: "\t", count: row.depth)
            guard line.hasPrefix(prefix) else { return plain }
            let body = line.dropFirst(row.depth)
            let literal: String?
            if row.style == .code || body.first?.isWhitespace == true {
                let block = remaining.prefix(row.breaks + 1).joined(separator: "\u{2028}")
                literal = String(block.dropFirst(row.depth))
                hierarchy.append(prefix)
            } else {
                literal = nil
                hierarchy.append(String(line))
            }
            // Cross-workspace attachment labels may have changed the offsets.
            let length = literal?.utf16.count ?? body.utf16.count
            rows.append(PastedRow(style: row.style, language: row.language, literal: literal,
                                  runs: row.length == length ? row.runs : []))
            remaining.removeFirst(row.breaks + 1)
        }
        guard remaining.isEmpty else { return plain }
        // The copied newline ends the preceding paragraph. Keep the destination
        // row and its children in place instead of recreating them from its text.
        if beforeRow {
            hierarchy.removeLast()
            rows.removeLast()
        }
        return (hierarchy.joined(separator: "\n"), rows, beforeRow)
    }
}
