import AppKit

extension OutlineEditor {
    // Each visible line includes its hidden descendants. Outline commands also
    // include the expanded descendants of every selected parent.
    private func rowRange(_ group: ClosedRange<Int>) -> ClosedRange<Int> {
        let last = isOutlineMode ? branchLines(group).upperBound : group.upperBound
        let stop = last + 1 < lines.count ? lines[last + 1].row : branch(lines[last].row).upperBound
        return lines[group.lowerBound].row...(stop - 1)
    }

    var selectedRowGroups: [ClosedRange<Int>] {
        var groups: [ClosedRange<Int>] = []
        for group in selectedLineGroups {
            let rows = rowRange(group)
            if let last = groups.last, last.upperBound >= rows.lowerBound {
                groups[groups.count - 1] = last.lowerBound...max(last.upperBound, rows.upperBound)
            } else {
                groups.append(rows)
            }
        }
        return groups
    }

    // Skip root rows before expanding folded branches. A root cannot move out,
    // so its hidden children must stay at their current depths too.
    private var outdentGroups: [ClosedRange<Int>] {
        selectedLineGroups.flatMap { group in
            group.split(whereSeparator: { outline.rows[lines[$0].row].depth == 0 }).compactMap { part in
                guard let first = part.first, let last = part.last else { return nil }
                return rowRange(first...last)
            }
        }
    }

    // In text mode retain the original columns. In outline mode only the
    // roots of copied branches are selected, even when their children are visible.
    private func duplicateSelection(in tree: Outline, groups: [ClosedRange<Int>], ids: [UInt64]) -> Selection {
        assert(groups.count == ids.count)
        var positions: [UInt64: UInt64] = [:]
        var copies: [Selection] = []
        var inserted = 0
        for (range, id) in zip(groups, ids) {
            let first = range.upperBound + 1 + inserted
            assert(tree.rows[first].id == id)
            var last = first
            for source in range {
                let target = first + (source - range.lowerBound)
                let oldID = outline.rows[source].id
                let newID = tree.rows[target].id
                positions[oldID] = newID
                visibility.copyFold(from: oldID, to: newID)
                if tree.rows[target].depth <= tree.rows[last].depth { last = target }
            }
            if isOutlineMode {
                // AppKit discards secondary carets. For disjoint copies select each
                // root's text, using the separator for an empty root.
                let root = tree.rows[last]
                let multiple = groups.count > 1
                copies.append(Selection(id, 0, through: root.id, end: multiple ? max(1, root.text.utf16.count) : 0,
                                        outline: true, reversed: multiple ? nil : false))
            }
            inserted += range.count
        }
        if !isOutlineMode {
            let original = selection()
            for part in [original] + original.additional {
                guard let first = positions[part.first], let last = positions[part.last] else { continue }
                copies.append(Selection(first, part.start, through: last, end: part.end))
            }
        }
        guard var result = copies.first else { return selection() }
        result.additional = Array(copies.dropFirst())
        return result
    }

    // A text-mode move can leave a child behind under a different parent.
    // Walk back from previously visible rows, opening only their new ancestors.
    private func foldsToOpen(afterMovingRowsIn tree: Outline) -> Set<UInt64> {
        guard !visibility.folded.isEmpty else { return [] }
        let visible = Set(lines.map { outline.rows[$0.row].id })
        var opening: Set<UInt64> = []
        var descendantDepth = 0
        for row in tree.rows.reversed() {
            if row.depth < descendantDepth {
                if visibility.folded.contains(row.id) { opening.insert(row.id) }
                descendantDepth = row.depth
            } else if visible.contains(row.id) {
                descendantDepth = row.depth
            }
        }
        return opening
    }

    private func editRows(_ op: Edit) {
        finishComposition()
        guard isEditable else { return }
        let groups = op == .outdentRows && focusID == nil ? outdentGroups : selectedRowGroups
        var edits: [(rows: ClosedRange<Int>, neighbor: String)] = []
        for rows in groups {
            let first = rows.lowerBound
            let root = lines[0].row
            if focusID != nil {
                let outdent = op == .outdent || op == .outdentRows
                let leaves = outdent && outline.rows[rows].contains { $0.depth <= outline.rows[root].depth + 1 }
                if first == root || leaves || (op == .upRows && first == root + 1) {
                    warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
                    return
                }
            }
            // Expanding disjoint roots can leave no gap between branches.
            // Delete adjoining branches together so the caret stays inside focus.
            if op == .deleteRows, let previous = edits.last?.rows, previous.upperBound + 1 == first {
                edits[edits.count - 1].rows = previous.lowerBound...rows.upperBound
                continue
            }
            var neighbor = ""
            if op == .upRows {
                guard let previous = lines.last(where: { $0.row < first }) else { return }
                neighbor = String(first - previous.row)
            } else if op == .downRows {
                let next = rows.upperBound + 1
                guard let last = lines.last, next <= last.row else { return }
                if visibility.folded.contains(outline.rows[next].id) { neighbor = String(branch(next).count) }
            }
            edits.append((rows, neighbor))
        }
        do {
            guard let (tree, ids) = try outline.editingRows(op, edits), let id = ids.first else { return }
            switch op {
            case .deleteRows:
                // A disjoint text deletion leaves the caret at the last removed paragraph.
                var target = !isOutlineMode && selectsWholeParagraphs ? ids[edits.count - 1] : id
                // At the end of the view the core's neighbor may be folded or outside focus.
                if let first = edits.first?.rows, let last = lines.last, first.contains(last.row),
                   let previous = lines.last(where: { $0.row < first.lowerBound }) {
                    target = outline.rows[previous.row].id
                }
                replaceTree(tree, at: Selection(target, 0, outline: isOutlineMode), name: "행 삭제")
            case .duplicate:
                let copies = duplicateSelection(in: tree, groups: groups, ids: ids)
                replaceTree(tree, at: copies, name: "행 복제")
            case .groupRows:
                replaceTree(tree, at: Selection(id, 0), name: "행 묶기", motion: .lineBreak(id))
            default:
                let mayReparent = op == .upRows || op == .downRows || op == .outdentRows
                let opening = mayReparent ? foldsToOpen(afterMovingRowsIn: tree) : []
                replaceTree(tree, at: selection(), name: "행 이동", motion: .move, expanding: opening)
            }
        } catch {
            presentError(error)
        }
    }

    override func insertTab(_ sender: Any?) {
        if !indentCode(outdent: false) { indentRow(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !indentCode(outdent: true) { outdentRow(sender) }
    }

    @objc func indentRow(_ sender: Any?) { editRows(isOutlineMode ? .indent : .indentRows) }
    @objc func outdentRow(_ sender: Any?) { editRows(isOutlineMode ? .outdent : .outdentRows) }
    @objc func moveRowUp(_ sender: Any?) { editRows(isOutlineMode ? .up : .upRows) }
    @objc func moveRowDown(_ sender: Any?) { editRows(isOutlineMode ? .down : .downRows) }
    @objc func groupRows(_ sender: Any?) { editRows(.groupRows) }
    @objc func duplicateRows(_ sender: Any?) { editRows(.duplicate) }
    @objc func deleteRows(_ sender: Any?) { editRows(.deleteRows) }
}
