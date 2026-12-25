import AppKit

extension OutlineEditor {
    func insertPart(_ part: WorkspacePart) throws {
        guard let workspace, isEditable, part.type != .text else { throw CocoaError(.fileWriteUnknown) }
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
                    if first + i == last && body.isEmpty {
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
        if let workspace { return workspace.copy(text, to: board, workspace: workspaceID) }
        return board.setString(text, forType: .string)
    }

    override func copy(_ sender: Any?) {
        finishComposition()
        _ = copySelection()
    }

    override func cut(_ sender: Any?) {
        finishComposition()
        guard isEditable else { return }
        if !isOutlineMode && !selectsWholeParagraphs && selectedParts.contains(where: protect) { return }
        if copySelection() { delete(sender) }
    }

    private func pasteRows(_ text: String) -> Bool {
        let at = lines[selectedLines.lowerBound].row
        guard outline.rows[at].id != focusID else { return false }
        let parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        do {
            guard let (tree, id) = try outline.editing(.pasteRows, at...at, parts.joined(separator: "\n")) else {
                return false
            }
            let depth = tree.rows[at].depth
            let last = tree.rows[at..<(at + parts.count)].last { $0.depth == depth }
            let selected = Selection(id, 0, through: last?.id, outline: true, reversed: false)
            replaceTree(tree, at: selected, name: "행 붙여넣기")
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.readSelection(from: board, type: type) }
        guard isEditable, let value = board.string(forType: type) else { return false }
        finishComposition()
        let text: String
        do { text = try workspace?.pasted(value, from: board, workspace: workspaceID) ?? value }
        catch { warn(error.localizedDescription); return false }
        if isOutlineMode { return pasteRows(text) }
        let parts = selectedParts
        editSelections(parts.isEmpty ? [selectedRange()] : parts, pasting: text)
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
