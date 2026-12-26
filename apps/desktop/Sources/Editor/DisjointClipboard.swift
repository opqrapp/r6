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

    // Keep the final group's first row, as a single body deletion would.
    // Delete the earlier paragraphs without merging their unselected neighbors.
    func deleteThroughLastBody() -> Bool {
        guard selectsThroughLastBody else { return false }
        guard isEditable, !selectedParts.contains(where: protect) else { return true }
        var groups = selectedRowGroups
        let final = groups.removeLast()
        let id = outline.rows[final.lowerBound].id
        if final.lowerBound < final.upperBound {
            groups.append((final.lowerBound + 1)...final.upperBound)
        }
        do {
            guard let (tree, _) = try outline.editingRows(.deleteRows, groups.map { ($0, "") }),
                  let index = tree.rows.firstIndex(where: { $0.id == id }) else { return true }
            try tree.setText("", at: index)
            replaceTree(tree, at: Selection(id, 0), name: "삭제")
        } catch {
            presentError(error)
        }
        return true
    }
}
