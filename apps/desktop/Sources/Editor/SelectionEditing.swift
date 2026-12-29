import AppKit

extension OutlineEditor {
    // Single-row pastes and cuts rebuild the tree rather than going through TextKit input.
    // Only identify a contiguous replacement if the selection and caret agree on its bounds.
    func contentChange(at index: Int, from old: Outline, to new: Outline,
                       before: Selection, after: Selection) -> WorkspaceChange {
        let fallback = WorkspaceChange.content(index)
        guard tracksReplacement else { return fallback }
        let previous = old.rows[index]
        let updated = new.rows[index]
        guard previous.id == updated.id, !before.outline, !after.outline,
              before.additional.isEmpty, after.additional.isEmpty,
              before.first == previous.id, before.last == previous.id,
              after.first == updated.id, after.last == updated.id else { return fallback }
        let original = previous.text.utf16.count
        let result = updated.text.utf16.count
        let delta = result - original
        guard delta != 0, before.end + delta == after.start || before.start + delta == after.end else { return fallback }
        let start = min(before.start, after.start)
        let range = NSRange(location: start, length: before.end - start)
        return .content(index, hint: CRDTEditHint(replacing: range, before: original, after: result))
    }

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
        guard canEditVisibleRows, composition.pending == nil, let primary = ranges.first, let storage = textStorage,
              validSelection(ranges, in: storage.mutableString), !ranges.contains(where: protect) else { return }
        let first = lines[line(at: primary.location)]
        let literal = styles.isEmpty && lines[line(at: NSMaxRange(primary))].controls.style == .code
        let input = value ?? ""
        let parts = literal ? [input.codeLines[...]] : input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let inserted = parts.joined(separator: "\n")
        if parts.count > 1 && outline.rows[first.row].id == focusID {
            warnMoveOutsideFocus()
            return
        }
        var edits: [Outline.Replacement] = []
        var splits: [Outline.SplitSelection] = []
        var deletion = Selection(outline.rows[first.row].id, 0)
        var insertion = following.map { Selection($0, 0) }
        var index = 0
        while index < ranges.count {
            var end = lines[line(at: ranges[index].location)]
            let group = index
            let initial = end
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
                    edits.append((start...(end.row - 1), text, []))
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
            let selections = ranges[group..<index].map {
                NSRange(location: $0.location - initial.start, length: $0.length)
            }
            if start != initial.row { splits.append((initial.row...end.row, selections)) }
            edits.append((start...end.row, text, start == initial.row ? selections : []))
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
            guard let (edited, id) = try base.replacing(edits, pasting: parts.count > 1, suffix: suffix,
                                                        splits: splits) else { return }
            if hidesCompletedRows, outline.rows.hasChecked, parts.count > 1, edits[0].rows.count > 1 {
                // A new sibling can take over the first row's hidden children.
                let next = edited.rows.index(after: first.row)
                let sibling = edited.rows.boundary(from: next, depth: edited.rows[first.row].depth)
                if edited.rows.distance(from: first.row, to: sibling) < parts.count,
                   protectCompletedDescendants(of: edits[0].rows) { return }
            }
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
            let single = tracksReplacement && source == nil && following == nil && ranges.count == 1 && edits.count == 1 &&
                edits[0].rows.count == 1 && parts.count == 1 && outline.rows.count == tree.rows.count &&
                outline.rows[first.row].id == tree.rows[first.row].id &&
                outline.rows[first.row].depth == tree.rows[first.row].depth
            replaceTree(tree, at: caret, name: value == nil ? "삭제" : "붙여넣기",
                        contentRow: single ? first.row : nil)
        } catch {
            presentError(error)
        }
    }
}
