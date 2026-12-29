import AppKit

extension OutlineEditor {
    func insertPart(_ part: WorkspacePart) throws {
        guard let workspace, canEditVisibleRows, part.type != .text, part.type != .style else {
            throw CocoaError(.fileWriteUnknown)
        }
        finishComposition()
        let token = try workspace.encode([part])
        let old = outline
        if isOutlineMode {
            _ = pasteRows(token)
        } else {
            let range = selectedRange()
            let identical = range.length == 1 && textStorage.map { sourceText($0, range) == token } == true
            replace(range, with: token)
            if identical { return }
        }
        guard old !== outline else { throw WorkspaceIssue("선택한 위치에 첨부를 삽입할 수 없습니다.") }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)), isPreparingImagePaste { return true }
        if let enabled = validateImagePaste(item.action) { return enabled }
        if item.action == #selector(editSelectedImage(_:)) { return canEditSelectedImage }
        if item.action == #selector(editWebLink(_:)) || item.action == #selector(unlinkWebLink(_:)) {
            return validateWebLinkCommand(item)
        }
        if !isEditable {
            switch item.action {
            case #selector(undo(_:)), #selector(redo(_:)), #selector(newRow(_:)), #selector(newChild(_:)),
                 #selector(groupRows(_:)), #selector(duplicateRows(_:)), #selector(deleteRows(_:)),
                 #selector(indentRow(_:)), #selector(outdentRow(_:)), #selector(moveRowUp(_:)), #selector(moveRowDown(_:)):
                return false
            default: break
            }
        }
        if isOutlineMode {
            switch item.action {
            case #selector(copy(_:)): return true
            case #selector(cut(_:)), #selector(delete(_:)): return isEditable
            default: break
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    // Like attachments, formatting follows the in-app copy only until the pasteboard changes.
    private static var copiedRows: (board: NSPasteboard.Name, change: Int, rows: [CopiedRow], cut: Bool)?

    private func wholeRows(cuttingParagraphs: Bool) -> (text: String, rows: [CopiedRow])? {
        let groups: [ClosedRange<Int>]
        var separator = false
        if isOutlineMode {
            groups = selectedRowGroups
        } else if selectedRanges.count > 1 {
            separator = selectsWholeParagraphs
            guard separator || selectsThroughLastBody else { return nil }
            groups = selectedRowGroups
        } else {
            let range = selectedRange()
            let first = lines[line(at: range.location)]
            let last = lines[line(at: NSMaxRange(range))]
            guard range.length > 0, range.location == first.start else { return nil }
            // A paragraph cut removes the separator but leaves the following
            // row in place, even when it is empty at the end of the document.
            separator = NSMaxRange(range) == last.start && (cuttingParagraphs || NSMaxRange(range) != textStorage?.length)
            guard separator || NSMaxRange(range) == last.start + outline.rows[last.row].text.utf16.count else { return nil }
            let end = separator ? outline.rows.index(before: last.row) : last.row
            groups = [first.row...end]
        }

        var text: [String] = []
        var rows: [CopiedRow] = []
        for group in groups {
            // When the selection leaves a branch, the next parent starts a new
            // root. Its descendants still belong to it, even below the initial depth.
            var base = outline.rows[group.lowerBound].depth
            for visible in excludingHiddenCompletedRows(from: group) {
                for row in outline.rows[visible] {
                    base = min(base, row.depth)
                    let copied = CopiedRow(row, base: base)
                    rows.append(copied)
                    text.append(String(repeating: "\t", count: copied.depth) + row.text)
                }
            }
        }
        if separator {
            rows.append(CopiedRow())
            text.append("")
        }
        return (text.joined(separator: "\n"), rows)
    }

    private func selectionCopy(cuttingParagraphs: Bool = false) -> (text: String, rows: [CopiedRow])? {
        guard !completionScopeIsEmpty else { return nil }
        if let whole = wholeRows(cuttingParagraphs: cuttingParagraphs) { return whole }
        let ranges = selectedParts
        guard let storage = textStorage, validSelection(ranges, in: storage.mutableString) else { return nil }
        let text = ranges.map { range -> String in
            let value = sourceText(storage, range)
            let first = line(at: range.location)
            let last = line(at: NSMaxRange(range))
            guard first != last else { return value }
            let parts = value.split(separator: "\n", omittingEmptySubsequences: false)
            var base = outline.rows[lines[first].row].depth
            var result = [String]()
            for (i, body) in parts.enumerated() {
                if first + i == last && body.isEmpty && NSMaxRange(range) != storage.length {
                    result.append("")
                    continue
                }
                let row = lines[first + i]
                let depth = outline.rows[row.row].depth
                base = min(base, depth)
                result.append(String(repeating: "\t", count: depth - base) + body)
                guard row.controls.collapsed, first + i < last else { continue }
                let children = branch(row.row).dropFirst()
                guard let start = children.first, let end = children.last else { continue }
                for visible in excludingHiddenCompletedRows(from: start...end) {
                    for child in outline.rows[visible] {
                        result.append(String(repeating: "\t", count: max(0, child.depth - base)) + child.text)
                    }
                }
            }
            return result.joined(separator: "\n")
        }.joined()
        return text.isEmpty ? nil : (text, [])
    }

    private func copySelection(cuttingParagraphs: Bool = false) -> Bool {
        guard let copied = selectionCopy(cuttingParagraphs: cuttingParagraphs) else { return false }
        let board = editingPasteboard
        board.clearContents()
        Self.copiedRows = nil
        let plain = copied.text.plainLines
        guard workspace?.copy(plain, to: board, workspace: workspaceID) ?? board.setString(plain, forType: .string)
        else { return false }
        Self.copiedRows = (board.name, board.changeCount, copied.rows, false)
        return true
    }

    override func copy(_ sender: Any?) {
        finishComposition()
        _ = copySelection()
    }

    override func cut(_ sender: Any?) {
        finishComposition()
        guard canEditVisibleRows else { return }
        if isOutlineMode || canReplaceParagraphs, protectCompletedRowDeletion(selectedRowGroups) { return }
        if !isOutlineMode, selectedRanges.count > 1 || !selectsWholeParagraphs,
           selectedParts.contains(where: protect) { return }
        let wholeDocument = !isOutlineMode && focusID == nil && selectedRanges.count == 1 &&
            lines.count > 1 && lines.count == outline.rows.count &&
            selectedRange() == NSRange(location: 0, length: textStorage?.length ?? 0)
        guard copySelection(cuttingParagraphs: !wholeDocument), let copy = Self.copiedRows else { return }
        let old = outline
        let ids = workspace?.ids
        let folds = visibility.folded
        let caret = afterPastingCutRows()
        let contiguous = selectedRanges.count == 1 && !copy.rows.isEmpty
        defer {
            if old !== outline {
                Self.copiedRows?.cut = true
                if contiguous {
                    pendingCut = CutRestoration(original: old, ids: ids, folds: folds, caret: caret,
                                                destination: selectedRange(), board: copy.board,
                                                change: copy.change, workspace: workspaceID)
                }
            }
        }
        // Cutting the whole document must leave a neutral insertion point, even
        // when the first or the final empty row is a code block.
        guard wholeDocument else { return delete(sender) }
        do {
            let last = lines.index(before: lines.endIndex)
            guard let (tree, id) = try outline.editing(.deleteRows, 0...last) else { return }
            replaceTree(tree, at: Selection(id, 0), name: "오려두기")
        } catch {
            presentError(error)
        }
    }

    private func pasteRows(_ text: String, styles: [PastedRow] = []) -> Bool {
        guard canEditVisibleRows else { return false }
        let at = lines[selectedLines.lowerBound].row
        guard outline.rows[at].id != focusID else { return false }
        let parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        do {
            guard let (tree, id) = try outline.editing(.pasteRows, at...at, parts.joined(separator: "\n")) else {
                return false
            }
            if styles.count == parts.count {
                for (i, row) in styles.enumerated() { try row.apply(to: tree, at: at + i) }
            }
            let depth = tree.rows[at].depth
            let last = tree.rows[at..<(at + parts.count)].last { $0.depth == depth }
            let selected = isOutlineMode
                ? Selection(id, 0, through: last?.id, outline: true, reversed: false)
                : Selection(outline.rows[at].id, 0)
            replaceTree(tree, at: selected, name: "행 붙여넣기")
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    // Only entire destination rows take the copied format. Partial text keeps its surrounding style.
    func applyingPasteStyles(_ styles: [PastedRow], to tree: Outline, at range: NSRange) throws -> Outline {
        let first = lines[line(at: range.location)]
        let last = lines[line(at: NSMaxRange(range))]
        guard range.location == first.start,
              NSMaxRange(range) == last.start + outline.rows[last.row].text.utf16.count,
              styles.count <= tree.rows.count - first.row else { return tree }
        var updated = tree
        for (i, row) in styles.enumerated() where row.literal != nil || tree.rows[first.row + i].style != row.style
            || tree.rows[first.row + i].runs != row.runs {
            // Identical text can still replace a row's style. Keep the original tree for undo.
            if updated === outline { updated = try outline.copying() }
            try row.apply(to: updated, at: first.row + i)
        }
        return updated
    }

    // Reuse the first group's final newline to preserve the following row.
    private func pasteParagraphs(_ value: String, styles: [PastedRow]) -> Bool {
        guard !selectedParts.contains(where: protect) else { return false }
        let groups = selectedLineGroups
        guard let first = groups.first, first.upperBound + 1 < lines.count else { return false }
        let after = lines[first.upperBound + 1]
        let start = selectedRange().location
        let body = NSRange(location: start, length: after.start - start - 1)
        var base = outline
        if groups.count > 1 {
            let remaining = Array(selectedRowGroups.dropFirst())
            do {
                guard let edited = try deletingParagraphs(remaining) else { return false }
                base = edited
            } catch {
                presentError(error)
                return false
            }
        }
        editSelections([body], pasting: value, styles: styles, following: outline.rows[after.row].id, in: base)
        return true
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard canEditVisibleRows else { return false }
        guard type == .string else { return super.readSelection(from: board, type: type) }
        guard let value = board.string(forType: type) else { return false }
        finishComposition()
        let text: String
        do {
            if try restoreCutRows(from: board) { return true }
            text = try workspace?.pasted(value, from: board, workspace: workspaceID) ?? value
        } catch { warn(error.localizedDescription); return false }
        let range = selectedRange()
        let copy = Self.copiedRows
        let matched = copy?.board == board.name && copy?.change == board.changeCount
        let rows = matched ? copy?.rows ?? [] : []
        // Re-parsing a partial selection as plain text would turn code breaks
        // into rows and indentation into children, even at the original position.
        if matched, !isOutlineMode, selectedRanges.count == 1, range.length > 0,
           let current = selectionCopy(), current.rows == rows, current.text.plainLines.utf8.elementsEqual(text.utf8) {
            guard !protect(range) else { return false }
            endTypingGroup()
            let caret = NSRange(location: NSMaxRange(range), length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
            return true
        }
        let paste = rowPaste(text, copied: rows)
        let last = line(at: NSMaxRange(range))
        // A copied paragraph is literal inside code. A cut paragraph can be
        // restored before the block when the caret is at its beginning.
        let destination = outline.rows[lines[last].row]
        let plainParagraph = paste.rows.isEmpty && text.last?.isNewline == true &&
            NSMaxRange(range) == lines[last].start && (selectedRanges.count == 1 || (rows.isEmpty && canReplaceParagraphs))
        if !isOutlineMode, range.length > 0, paste.beforeRow || plainParagraph {
            let value = plainParagraph ? String(text.dropLast()) : paste.text
            return pasteParagraphs(value, styles: paste.rows)
        }
        let canInsert = destination.style != .code || (copy?.cut == true && destination.id != focusID)
        if isOutlineMode || (paste.beforeRow && canInsert) {
            return pasteRows(paste.text, styles: paste.rows)
        }
        if selectedRanges.count == 1, lines[last].controls.style == .code,
           line(at: range.location) == last || paste.rows.isEmpty {
            replace(range, with: text)
            return true
        }
        let parts = selectedParts
        editSelections(parts.isEmpty ? [range] : parts, pasting: paste.text, styles: paste.rows)
        return true
    }

    override func paste(_ sender: Any?) {
        guard canEditVisibleRows else { return }
        finishComposition()
        endTypingGroup()
        let board = editingPasteboard
        if ClipboardImage.prefersImage(on: board) {
            readClipboardImage(from: board)
        } else if board.availableType(from: [.string]) != nil {
            _ = readSelection(from: board, type: .string)
        } else if !isOutlineMode {
            super.paste(sender)
        }
        endTypingGroup()
    }
}
