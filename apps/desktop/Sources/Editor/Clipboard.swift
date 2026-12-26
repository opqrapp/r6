import AppKit

extension OutlineEditor {
    func insertPart(_ part: WorkspacePart) throws {
        guard let workspace, isEditable, part.type != .text, part.type != .style else { throw CocoaError(.fileWriteUnknown) }
        finishComposition()
        let token = try workspace.encode([part])
        let old = outline
        if isOutlineMode {
            _ = pasteRows(token)
        } else {
            let range = selectedRange()
            if range.length == 1, let storage = textStorage, sourceText(storage, range) == token { return }
            replace(range, with: token)
        }
        guard old !== outline else { throw WorkspaceIssue("선택한 위치에 첨부를 삽입할 수 없습니다.") }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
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

    private func wholeRows() -> [CopiedRow] {
        if isOutlineMode {
            return selectedRowGroups.flatMap { group in
                let rows = outline.rows[group]
                let base = rows.map(\.depth).min() ?? 0
                return rows.map { CopiedRow($0, base: base) }
            }
        }
        guard selectedRanges.count == 1 else { return [] }
        let range = selectedRange()
        let first = lines[line(at: range.location)]
        let last = lines[line(at: NSMaxRange(range))]
        guard range.location == first.start else { return [] }
        let base = outline.rows[first.row].depth
        if NSMaxRange(range) == last.start, NSMaxRange(range) != textStorage?.length {
            // The trailing newline also starts an empty paragraph at the destination.
            return outline.rows[first.row..<last.row].map { CopiedRow($0, base: base) }
                + [CopiedRow()]
        }
        guard NSMaxRange(range) == last.start + outline.rows[last.row].text.utf16.count else { return [] }
        return outline.rows[first.row...last.row].map { CopiedRow($0, base: base) }
    }

    private func copySelection() -> Bool {
        let text: String
        if isOutlineMode {
            text = selectedRowGroups.map { rows in
                let base = outline.rows[rows].map(\.depth).min() ?? 0
                return outline.rows[rows].map {
                    String(repeating: "\t", count: $0.depth - base) + $0.text
                }.joined(separator: "\n")
            }.joined(separator: "\n")
        } else {
            let ranges = selectedParts
            guard let storage = textStorage, validSelection(ranges, in: storage.mutableString) else { return false }
            text = ranges.map { range -> String in
                let value = sourceText(storage, range)
                let first = line(at: range.location)
                let last = line(at: NSMaxRange(range))
                guard first != last else { return value }
                let parts = value.split(separator: "\n", omittingEmptySubsequences: false)
                let base = outline.rows[lines[first].row].depth
                var result = [String]()
                for (i, body) in parts.enumerated() {
                    if first + i == last && body.isEmpty && NSMaxRange(range) != storage.length {
                        result.append("")
                        continue
                    }
                    let row = lines[first + i]
                    let depth = outline.rows[row.row].depth
                    result.append(String(repeating: "\t", count: max(0, depth - base)) + body)
                    if row.controls.collapsed && first + i < last {
                        for child in outline.rows[branch(row.row).dropFirst()] {
                            result.append(String(repeating: "\t", count: max(0, child.depth - base)) + child.text)
                        }
                    }
                }
                return result.joined(separator: "\n")
            }.joined()
            guard !text.isEmpty else { return false }
        }
        let board = editingPasteboard
        board.clearContents()
        Self.copiedRows = nil
        let plain = text.plainLines
        guard workspace?.copy(plain, to: board, workspace: workspaceID) ?? board.setString(plain, forType: .string)
        else { return false }
        let rows = wholeRows()
        if !rows.isEmpty { Self.copiedRows = (board.name, board.changeCount, rows, false) }
        return true
    }

    override func copy(_ sender: Any?) {
        finishComposition()
        _ = copySelection()
    }

    override func cut(_ sender: Any?) {
        finishComposition()
        guard isEditable else { return }
        if !isOutlineMode && !selectsWholeParagraphs && selectedParts.contains(where: protect) { return }
        guard copySelection() else { return }
        // Cutting the whole document must leave a neutral insertion point, even
        // when the first or the final empty row is a code block.
        guard !isOutlineMode, focusID == nil, selectedRanges.count == 1,
              lines.count > 1, lines.count == outline.rows.count,
              selectedRange() == NSRange(location: 0, length: textStorage?.length ?? 0) else {
            let old = outline
            delete(sender)
            if old !== outline { Self.copiedRows?.cut = true }
            return
        }
        do {
            let last = lines.index(before: lines.endIndex)
            guard let (tree, id) = try outline.editing(.deleteRows, 0...last) else { return }
            replaceTree(tree, at: Selection(id, 0), name: "오려두기")
        } catch {
            presentError(error)
        }
    }

    private func pasteRows(_ text: String, styles: [PastedRow] = []) -> Bool {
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
        for (i, row) in styles.enumerated() where row.literal != nil || tree.rows[first.row + i].style != row.style {
            // Identical text can still replace a row's style. Keep the original tree for undo.
            if updated === outline { updated = try outline.copying() }
            try row.apply(to: updated, at: first.row + i)
        }
        return updated
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.readSelection(from: board, type: type) }
        guard isEditable, let value = board.string(forType: type) else { return false }
        finishComposition()
        let text: String
        do { text = try workspace?.pasted(value, from: board, workspace: workspaceID) ?? value }
        catch { warn(error.localizedDescription); return false }
        let range = selectedRange()
        let copy = Self.copiedRows
        let matched = copy?.board == board.name && copy?.change == board.changeCount
        let paste = rowPaste(text, copied: matched ? copy?.rows ?? [] : [])
        let last = line(at: NSMaxRange(range))
        // A copied paragraph is literal inside code. A cut paragraph can be
        // restored before the block when the caret is at its beginning.
        let destination = outline.rows[lines[last].row]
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
        finishComposition()
        endTypingGroup()
        if editingPasteboard.availableType(from: [.string]) != nil {
            _ = readSelection(from: editingPasteboard, type: .string)
        } else if !isOutlineMode {
            super.paste(sender)
        }
        endTypingGroup()
    }
}
