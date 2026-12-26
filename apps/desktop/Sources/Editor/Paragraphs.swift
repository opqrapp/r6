import AppKit

private struct ParagraphKey: Hashable {
    let depth: Int
    let style: RowStyle
    let marker: CGFloat
    let spacing: CGFloat
}

extension OutlineEditor {
    func indent(for depth: Int, width: CGFloat? = nil) -> CGFloat {
        min(CGFloat(depth) * 24, max(0, (width ?? bounds.width) - 210))
    }

    // TextKit lays out an empty final row with the preceding paragraph's spacing.
    // Reserve a code header on that paragraph, even after the first character is typed.
    private func spacing(after index: Int, in lines: [Line]) -> CGFloat {
        let gap: CGFloat = lines[index].controls.style == .code ? 14 : RowLayout.lineHeight - 24
        let next = lines.index(after: index)
        return next < lines.count && lines[next].controls.style == .code ? gap + RowLayout.codeHeaderHeight : gap
    }

    private func paragraphKey(at index: Int, base: Int) -> ParagraphKey {
        let line = lines[index]
        return ParagraphKey(depth: outline.rows[line.row].depth - base, style: line.controls.style,
                            marker: line.controls.markerWidth, spacing: spacing(after: index, in: lines))
    }

    private func paragraphStyle(for key: ParagraphKey) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent(for: key.depth) + key.marker
        style.headIndent = style.firstLineHeadIndent
        // Continue AppKit's 28pt tab stops past the twelfth. A deeper indent can
        // otherwise leave no stop for a pasted tab and collapse the text layout.
        style.defaultTabInterval = 28
        style.minimumLineHeight = 24
        style.paragraphSpacing = key.spacing
        if key.style == .code {
            style.tailIndent = -14
            let interval = ("    " as NSString).size(withAttributes: [.font: font(for: .code)]).width
            style.defaultTabInterval = interval
            style.tabStops = [NSTextTab(textAlignment: .left, location: style.headIndent + interval)]
            style.lineBreakMode = .byCharWrapping
        }
        return style
    }

    func font(for style: RowStyle) -> NSFont {
        switch style {
        case .code: .monospacedSystemFont(ofSize: 16, weight: .regular)
        case .heading1: .systemFont(ofSize: 32, weight: .bold)
        case .heading2: .systemFont(ofSize: 28, weight: .bold)
        case .heading3: .systemFont(ofSize: 25, weight: .semibold)
        case .heading4: .systemFont(ofSize: 22, weight: .semibold)
        case .heading5: .systemFont(ofSize: 20, weight: .semibold)
        case .heading6: .systemFont(ofSize: 18, weight: .semibold)
        default: rowFont
        }
    }

    private func attributes(for key: ParagraphKey) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [
            .font: font(for: key.style), .foregroundColor: NSColor.textColor,
            .paragraphStyle: paragraphStyle(for: key)
        ]
        if key.style == .checked {
            result[.foregroundColor] = NSColor.secondaryLabelColor
            result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return result
    }

    func useTypingStyle(of line: Line) {
        let key = paragraphKey(at: self.line(at: line.start), base: outline.rows[lines[0].row].depth)
        let current = typingAttributes
        let paragraph = current[.paragraphStyle] as? NSParagraphStyle
        if paragraph?.firstLineHeadIndent != indent(for: key.depth) + key.marker
            || paragraph?.paragraphSpacing != key.spacing
            || current[.font] as? NSFont != font(for: key.style)
            || (current[.strikethroughStyle] != nil) != (key.style == .checked) {
            typingAttributes = attributes(for: key)
        }
    }

    func paragraphs(reusing: Bool, oldRows: OutlineRows, oldLines: [Line], base: Int)
        -> (body: NSMutableAttributedString, first: Int, oldEnd: Int) {
        // The IME may have changed storage already; only reuse paragraphs on structural edits.
        var first = 0, oldEnd = oldLines.count, end = lines.count
        if reusing, styledWidth == bounds.width, oldRows[oldLines[0].row].depth == base {
            func same(_ a: Int, _ b: Int) -> Bool {
                let old = oldRows[oldLines[a].row], row = outline.rows[lines[b].row]
                return old.id == row.id && old.depth == row.depth && old.language == row.language
                    && oldLines[a].controls == lines[b].controls
                    && spacing(after: a, in: oldLines) == spacing(after: b, in: lines)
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
        var styles: [ParagraphKey: [NSAttributedString.Key: Any]] = [:]
        var key: ParagraphKey?
        var run = ""
        func appendRun() {
            guard let key else { return }
            let attrs = styles[key] ?? attributes(for: key)
            styles[key] = attrs
            body.append(NSAttributedString(string: run, attributes: attrs))
            run = ""
        }
        for i in first..<end {
            let row = outline.rows[lines[i].row]
            let next = paragraphKey(at: i, base: base)
            if next != key {
                appendRun()
                key = next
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
        for i in lines.indices.reversed() {
            let line = lines[i]
            var start = line.start
            if let pending = composition.pending, line.row > pending.line.row {
                // A marked replacement can span multiple rows. Only the suffix retains its offsets from the end.
                if line.row <= pending.lastRow { continue }
                start = storage.length - (originalEnd - line.start)
            }
            assert(start >= 0 && start <= end)
            let depth = outline.rows[line.row].depth - base
            if start < end, changed(depth) || (redrawTail && end == storage.length) {
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(for: paragraphKey(at: i, base: base)),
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
