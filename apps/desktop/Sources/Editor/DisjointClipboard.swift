import AppKit

extension OutlineEditor {
    // A complete final body has no trailing newline. A folded last title
    // still represents text only, not the hidden rows in its branch.
    var selectsThroughLastBody: Bool {
        guard selectedRanges.count > 1, let range = selectedRanges.last?.rangeValue,
              let last = lines.last, !last.controls.collapsed, NSMaxRange(range) > last.start,
              NSMaxRange(range) == textStorage?.length else { return false }
        return selectedRanges.allSatisfy { value in
            let part = value.rangeValue
            return part.length > 0 && part == textRange(lineRange(part), includingBreak: true)
        }
    }

    var canReplaceParagraphs: Bool { selectsWholeParagraphs || selectsThroughLastBody }

    // A body without a trailing newline leaves its first row empty. A paste
    // can clear just that body while replacing the earlier group separately.
    func deletingParagraphs(_ ranges: [ClosedRange<Int>]) throws -> Outline? {
        guard !protectCompletedRowDeletion(ranges) else { return nil }
        var groups = ranges
        let final = selectsThroughLastBody ? groups.popLast() : nil
        if let final, final.lowerBound < final.upperBound {
            groups.append((final.lowerBound + 1)...final.upperBound)
        }
        let tree: Outline
        if groups.isEmpty {
            tree = try outline.copying()
        } else {
            guard let (edited, _) = try outline.editingRows(.deleteRows, groups.map { ($0, "") }) else { return nil }
            tree = edited
        }
        if let final {
            let id = outline.rows[final.lowerBound].id
            guard let index = tree.rows.index(ofID: id) else { return nil }
            try tree.setText("", at: index)
        }
        return tree
    }

    func deleteThroughLastBody() -> Bool {
        guard selectsThroughLastBody else { return false }
        guard canEditVisibleRows, !selectedParts.contains(where: protect) else { return true }
        let groups = selectedRowGroups
        do {
            guard let final = groups.last, let tree = try deletingParagraphs(groups) else { return true }
            let id = outline.rows[final.lowerBound].id
            replaceTree(tree, at: Selection(id, 0), name: "삭제")
        } catch {
            presentError(error)
        }
        return true
    }
}
