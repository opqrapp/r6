import AppKit

extension OutlineEditor {
    var selectedParts: [NSRange] {
        selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
    }

    // NSTextView accepts programmatic selections between the UTF-16 halves of an emoji.
    // Reject the whole edit before extracting a substring could introduce U+FFFD.
    func validSelection(_ ranges: [NSRange], in source: NSString) -> Bool {
        func boundary(_ index: Int) -> Bool {
            index == source.length || !CFStringIsSurrogateLowCharacter(source.character(at: index))
        }
        var end = 0
        for range in ranges {
            guard range.location >= end, range.length <= source.length - range.location,
                  boundary(range.location), boundary(NSMaxRange(range)) else { return false }
            end = NSMaxRange(range)
        }
        return true
    }

    // A paste inserts once at the first selection. Delete leaves the caret at the last.
    // Build each affected paragraph from the original UTF-16 buffer before changing the tree.
    func editSelections(_ ranges: [NSRange], pasting value: String? = nil, styles: [PastedRow] = [],
                        following: UInt64? = nil, in source: Outline? = nil) {
        guard isEditable, composition.pending == nil, let primary = ranges.first, let storage = textStorage,
              validSelection(ranges, in: storage.mutableString), !ranges.contains(where: protect) else { return }
        let first = lines[line(at: primary.location)]
        let literal = styles.isEmpty && lines[line(at: NSMaxRange(primary))].controls.style == .code
        let input = value ?? ""
        let parts = literal ? [input.codeLines[...]] : input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let inserted = parts.joined(separator: "\n")
        if parts.count > 1 && outline.rows[first.row].id == focusID {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return
        }
        var edits: [(rows: ClosedRange<Int>, text: String)] = []
        var deletion = Selection(outline.rows[first.row].id, 0)
        var insertion = following.map { Selection($0, 0) }
        var index = 0
        while index < ranges.count {
            var end = lines[line(at: ranges[index].location)]
            var start = end.row
            var cursor = end.start
            var text = ""
            // Between disjoint selections a surviving soft break can be the new
            // boundary of the code row. Later selections still edit that same row.
            func append(_ segment: String, inserting: Bool = false) {
                if start < end.row, end.controls.style == .code,
                   inserting || outline.rows[start].style != .code || (edits.isEmpty && parts.count > 1),
                   let split = segment.firstIndex(of: "\u{2028}") {
                    text += segment[..<split]
                    edits.append((start...(end.row - 1), text))
                    start = end.row
                    text = String(segment[segment.index(after: split)...])
                } else {
                    text += segment
                }
            }
            repeat {
                let range = ranges[index]
                append(sourceText(storage, NSRange(location: cursor, length: range.location - cursor)))
                cursor = NSMaxRange(range)
                end = lines[line(at: cursor)]
                if index == 0 {
                    append(inserted, inserting: true)
                    if literal && following == nil { insertion = Selection(outline.rows[start].id, text.utf16.count) }
                }
                index += 1
            } while index < ranges.count && lines[line(at: ranges[index].location)].row == end.row
            deletion = Selection(outline.rows[start].id, text.utf16.count)
            let limit = end.start + outline.rows[end.row].text.utf16.count
            append(sourceText(storage, NSRange(location: cursor, length: limit - cursor)))
            if edits.isEmpty && parts.count > 1 && protectFoldedChildren(of: end) { return }
            edits.append((start...end.row, text))
        }
        var suffix = ""
        if parts.count > 1 {
            // Existing whitespace after the caret is body text, never pasted indentation.
            let boundary = primary.location - first.start + inserted.utf16.count
            let text = edits[0].text as NSString
            suffix = text.substring(from: boundary)
            edits[0].text = text.substring(to: boundary)
        }
        do {
            let base = source ?? outline
            guard let (edited, id) = try base.replacing(edits, pasting: parts.count > 1, suffix: suffix) else { return }
            let tree = styles.count == parts.count
                ? try applyingPasteStyles(styles, to: edited, at: primary) : edited
            var offset = primary.location - first.start + (parts.last?.utf16.count ?? 0)
            if parts.count > 1 || styles.first?.literal != nil, let index = tree.rows.index(ofID: id) {
                offset = tree.rows[index].text.utf16.count - suffix.utf16.count
                assert(offset >= 0)
            }
            let caret = value == nil ? deletion : insertion ?? Selection(id, offset)
            if tree === outline {
                endTypingGroup()
                restore(caret)
                scrollRangeToVisible(selectedRange())
                return
            }
            replaceTree(tree, at: caret, name: value == nil ? "삭제" : "붙여넣기")
        } catch {
            presentError(error)
        }
    }
}
