import Foundation

extension OutlineEditor {
    // Save only the boundaries, so attachment tokens always come from the destination workspace.
    struct CopiedRow {
        let style: RowStyle
        let language: String?
        let depth: Int
        let breaks: Int

        init() {
            style = .normal
            language = nil
            depth = 0
            breaks = 0
        }

        init(_ row: Row, base: Int) {
            style = row.style
            language = row.language
            depth = max(0, row.depth - base)
            breaks = row.style == .code ? row.text.unicodeScalars.count(where: { $0 == "\u{2028}" }) : 0
        }
    }

    struct PastedRow {
        let style: RowStyle
        let language: String?
        let code: String?

        @MainActor func apply(to tree: Outline, at index: Int) throws {
            try tree.setStyle(style, at: index)
            if let code {
                try tree.setLanguage(language, at: index)
                try tree.setText(code, at: index)
            }
        }
    }

    // Paste the hierarchy first. A code block's tabs and newlines are literal text,
    // so they cannot be passed through the indentation parser.
    func rowPaste(_ text: String, copied: [CopiedRow]) -> (text: String, rows: [PastedRow]) {
        guard !copied.isEmpty else { return (text, []) }
        if !isOutlineMode {
            let range = selectedRange()
            let last = lines[line(at: NSMaxRange(range))]
            guard selectedRanges.count == 1, range.location == lines[line(at: range.location)].start,
                  NSMaxRange(range) == last.start + outline.rows[last.row].text.utf16.count else { return (text, []) }
        }
        var remaining = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
        var hierarchy: [String] = []
        var rows: [PastedRow] = []
        for row in copied {
            guard row.breaks < remaining.count, let line = remaining.first else { return (text, []) }
            var code: String?
            if row.style == .code {
                let prefix = String(repeating: "\t", count: row.depth)
                guard line.hasPrefix(prefix) else { return (text, []) }
                let body = remaining.prefix(row.breaks + 1).joined(separator: "\u{2028}")
                code = String(body.dropFirst(row.depth))
                hierarchy.append(prefix)
            } else {
                hierarchy.append(String(line))
            }
            rows.append(PastedRow(style: row.style, language: row.language, code: code))
            remaining.removeFirst(row.breaks + 1)
        }
        guard remaining.isEmpty else { return (text, []) }
        return (hierarchy.joined(separator: "\n"), rows)
    }
}
