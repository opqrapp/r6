import AppKit

extension OutlineEditor {
    func indent(for depth: Int, width: CGFloat? = nil) -> CGFloat {
        min(CGFloat(depth) * 24, max(0, (width ?? bounds.width) - 210))
    }

    private func paragraphStyle(for depth: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent(for: depth)
        style.headIndent = style.firstLineHeadIndent
        // Continue AppKit's 28pt tab stops past the twelfth. A deeper indent can
        // otherwise leave no stop for a pasted tab and collapse the text layout.
        style.defaultTabInterval = 28
        style.minimumLineHeight = 24
        style.paragraphSpacing = RowLayout.lineHeight - style.minimumLineHeight
        return style
    }

    func attributes(for depth: Int) -> [NSAttributedString.Key: Any] {
        [.font: rowFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraphStyle(for: depth)]
    }

    func useTypingStyle(of line: Line) {
        let depth = outline.rows[line.row].depth - outline.rows[lines[0].row].depth
        if (typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent != indent(for: depth) {
            typingAttributes = attributes(for: depth)
        }
    }

    func paragraphs(reusing: Bool, oldRows: [Row], oldLines: [Line], base: Int)
        -> (body: NSMutableAttributedString, first: Int, oldEnd: Int) {
        // The IME may have changed storage already; only reuse paragraphs on structural edits.
        var first = 0, oldEnd = oldLines.count, end = lines.count
        if reusing, styledWidth == bounds.width, oldRows[oldLines[0].row].depth == base {
            func same(_ a: Int, _ b: Int) -> Bool {
                let old = oldRows[oldLines[a].row], row = outline.rows[lines[b].row]
                return old.id == row.id && old.depth == row.depth && oldLines[a].controls == lines[b].controls
                    && old.text.utf8.elementsEqual(row.text.utf8)
            }
            // The last paragraph can gain or lose its newline.
            while first + 1 < min(oldEnd, end), same(first, first) { first += 1 }
            // Refresh the fragment that also owns the trailing blank when its indent changes.
            if first > 0, first == end - 1, outline.rows[lines[first].row].text.isEmpty { first -= 1 }
            while oldEnd > first, end > first, same(oldEnd - 1, end - 1) {
                oldEnd -= 1
                end -= 1
            }
        }

        let body = NSMutableAttributedString()
        var styles: [Int: [NSAttributedString.Key: Any]] = [:]
        // Consecutive rows at one depth share a paragraph style. Build one attributed run.
        var depth = base
        var run = ""
        func appendRun() {
            let attrs = styles[depth] ?? attributes(for: depth - base)
            styles[depth] = attrs
            body.append(NSAttributedString(string: run, attributes: attrs))
            run = ""
        }
        for i in first..<end {
            let row = outline.rows[lines[i].row]
            if row.depth != depth {
                appendRun()
                depth = row.depth
            }
            run += row.text
            if i + 1 < lines.count { run += "\n" }
        }
        appendRun()
        workspace?.decorate(body, resolve: resolveAsset)
        return (body, first, oldEnd)
    }

    func refreshIndents() {
        let oldWidth = styledWidth
        styledWidth = bounds.width
        func changed(_ depth: Int) -> Bool {
            indent(for: depth, width: oldWidth) != indent(for: depth)
        }
        // Most resizes leave every paragraph below the indent limit.
        guard changed(deepestLevel), let storage = textStorage, let last = lines.last else { return }
        let base = outline.rows[lines[0].row].depth
        // TextKit draws the last empty row in the preceding paragraph, even if only the empty row moved.
        let redrawTail = last.start == storage.length && changed(outline.rows[last.row].depth - base)
        let originalEnd = NSMaxRange(NSRange(location: last.start, length: outline.rows[last.row].text.utf16.count))
        var end = storage.length
        storage.beginEditing()
        for line in lines.reversed() {
            var start = line.start
            if let pending = composition.pending, line.row > pending.line.row {
                // A marked replacement can span multiple rows. Only the suffix retains its offsets from the end.
                if line.row <= pending.lastRow { continue }
                start = storage.length - (originalEnd - line.start)
            }
            assert(start >= 0 && start <= end)
            let depth = outline.rows[line.row].depth - base
            if start < end, changed(depth) || (redrawTail && end == storage.length) {
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(for: depth),
                                     range: NSRange(location: start, length: end - start))
            }
            end = start
        }
        storage.endEditing()
        if let pending = composition.pending { useTypingStyle(of: pending.line) }
        else if last.start == storage.length { useTypingStyle(of: last) }
        updateInsertionPointStateAndRestartTimer(false)
    }
}
