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
    private func spacing(for style: RowStyle, next: RowStyle?) -> CGFloat {
        let gap: CGFloat
        if style == .code { gap = 14 }
        else { gap = next == .code ? ParagraphFonts.defaultGap : paragraphFonts.paragraphGap }
        return next == .code ? gap + RowLayout.codeHeaderHeight : gap
    }

    private func spacing(after index: Int, in lines: VisibleLines) -> CGFloat {
        let next = lines.index(after: index)
        return spacing(for: lines[index].controls.style, next: next < lines.count ? lines[next].controls.style : nil)
    }

    private func paragraphKey(at index: Int, base: Int, depth: Int? = nil) -> ParagraphKey {
        let line = lines[index]
        return ParagraphKey(depth: (depth ?? outline.rows[line.row].depth) - base, style: line.controls.style,
                            marker: line.controls.markerWidth, spacing: spacing(after: index, in: lines))
    }

    private func paragraphStyle(for key: ParagraphKey) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent(for: key.depth) + key.marker
        style.headIndent = style.firstLineHeadIndent
        // Continue AppKit's 28pt tab stops past the twelfth. A deeper indent can
        // otherwise leave no stop for a pasted tab and collapse the text layout.
        style.defaultTabInterval = 28
        style.minimumLineHeight = paragraphFonts.minimumLineHeight(for: key.style)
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

    var rowFont: NSFont { paragraphFonts.body }

    func refreshParagraphHeights(in storage: NSTextStorage) {
        let base = outline.rows[lines[0].row].depth
        // Adjacent paragraphs can share a style even across inline font changes.
        let all = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.paragraphStyle, in: all) { _, range, _ in
            let key = self.paragraphKey(at: self.line(at: range.location), base: base)
            guard key.style != .code else { return }
            storage.addAttribute(.paragraphStyle, value: self.paragraphStyle(for: key), range: range)
        }
    }

    func trailingBlankAttributes(spacingBefore gap: CGFloat) -> [NSAttributedString.Key: Any] {
        let key = paragraphKey(at: lines.index(before: lines.endIndex), base: outline.rows[lines[0].row].depth)
        let style = paragraphStyle(for: key)
        style.paragraphSpacingBefore = gap
        return [.font: font(for: key.style), .paragraphStyle: style]
    }

    func font(for style: RowStyle) -> NSFont {
        paragraphFonts.font(for: style)
    }

    private func attributes(for key: ParagraphKey) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [
            .font: font(for: key.style),
            .foregroundColor: key.style == .code ? NSColor.textColor : NSColor.padoInk,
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
            || paragraph?.minimumLineHeight != paragraphFonts.minimumLineHeight(for: key.style)
            || paragraph?.paragraphSpacing != key.spacing
            || current[.font] as? NSFont != font(for: key.style)
            || (current[.strikethroughStyle] != nil) != (key.style == .checked)
            || current[.obliqueness] != nil || current[.toolTip] != nil || current[.backgroundColor] != nil
            || current[.webLink] != nil || current[.webLinkEnd] != nil || current[.kern] != nil {
            typingAttributes = attributes(for: key)
        }
    }

    enum ParagraphReuse: Equatable {
        case none
        case matching
        case except(row: Int)
    }

    func paragraphs(reusing reuse: ParagraphReuse, previous: Outline, oldLines: VisibleLines, base: Int)
        -> (body: NSMutableAttributedString, first: Int, oldEnd: Int) {
        let lines = self.lines, rows = outline.rows, oldRows = previous.rows
        var first = 0, oldEnd = oldLines.count, end = lines.count
        if reuse != .none, styledWidth == bounds.width, oldRows[oldLines[0].row].depth == base {
            let change = outline.change(from: previous)
            let sameTree = outline === previous
            func same(_ a: Int, _ b: Int) -> Bool {
                let before = oldLines[a], after = lines[b]
                // Text undo mutates the same outline, so both snapshots already contain the new text.
                guard reuse != .except(row: after.row), before.controls == after.controls,
                      spacing(after: a, in: oldLines) == spacing(after: b, in: lines) else { return false }
                if sameTree { return before.row == after.row }
                // Compare source indices, since folding can shift both visible ends independently.
                if let change {
                    if before.row == after.row, before.row < change.before.lowerBound { return true }
                    if before.row >= change.before.upperBound,
                       before.row - change.before.upperBound == after.row - change.after.upperBound { return true }
                }
                let old = oldRows[before.row], row = rows[after.row]
                return old.id == row.id && old.depth == row.depth && old.language == row.language
                    && old.runs == row.runs && sameUTF8(old.text, row.text)
            }
            // The last paragraph can gain or lose its newline. The row before the edit
            // can gain a child or change spacing when the next paragraph becomes code.
            var limit = min(oldEnd, end) - 1
            if lines.direct != nil, oldLines.direct != nil {
                if case .except(let row) = reuse {
                    first = row
                    limit = row
                    oldEnd = row + 1
                    end = row + 1
                } else if let change {
                    limit = min(limit, change.before.lowerBound)
                    first = max(0, limit - 1)
                    let extra = lines.renumberedSuffix(from: change.after.upperBound, previous: oldLines,
                                                       oldEnd: change.before.upperBound)
                    oldEnd = change.before.upperBound + extra
                    end = change.after.upperBound + extra
                }
            }
            while first < limit, same(first, first) { first += 1 }
            // Refresh the fragment that also owns the trailing blank when its indent changes.
            if first > 0, first == lines.count - 1, rows[lines[first].row].text.isEmpty { first -= 1 }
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
        func append(_ row: Row, key next: ParagraphKey, newline: Bool) {
            if row.needsInlineStyle {
                appendRun()
                key = nil
                let start = body.length
                let attrs = styles[next] ?? attributes(for: next)
                styles[next] = attrs
                body.append(NSAttributedString(string: row.text + (newline ? "\n" : ""), attributes: attrs))
                decorateInline(row, in: body, at: start)
                return
            }
            if next != key {
                appendRun()
                key = next
            }
            run += row.text
            if newline { run += "\n" }
        }
        if lines.direct != nil, first == 0, end == lines.count {
            // On first load, visit the rope leaves in order instead of seeking each row.
            var iterator = rows.makeIterator()
            var current = iterator.next()
            var index = 0
            while let row = current {
                current = iterator.next()
                let number = row.style == .numbered ? lines[index].controls.number : 0
                let key = ParagraphKey(depth: row.depth, style: row.style,
                                       marker: RowLayout.Controls.markerWidth(for: row.style, number: number),
                                       spacing: spacing(for: row.style, next: current?.style))
                append(row, key: key, newline: current != nil)
                index += 1
            }
        } else if lines.direct == nil, first < end {
            // A projected run is contiguous except where a folded branch hides descendants.
            var next = lines[first].row
            var iterator = rows.makeIterator(startingAt: next)
            for i in first..<end {
                let index = lines[i].row
                if index != next { iterator = rows.makeIterator(startingAt: index) }
                let row = iterator.next()!
                let key = paragraphKey(at: i, base: base, depth: row.depth)
                append(row, key: key, newline: i + 1 < lines.count)
                next = index + 1
            }
        } else {
            for i in first..<end {
                append(rows[lines[i].row], key: paragraphKey(at: i, base: base), newline: i + 1 < lines.count)
            }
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
