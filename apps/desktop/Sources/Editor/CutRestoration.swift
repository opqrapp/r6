import AppKit

extension OutlineEditor {
    // Deleting a parent can promote its children. Indented clipboard text alone
    // cannot reconstruct that boundary, or tell an empty code row from a separator.
    struct CutRestoration {
        weak var original: Outline?
        let ids: [UInt64: String]?
        let folds: Set<UInt64>
        let caret: Selection
        let destination: NSRange
        let board: NSPasteboard.Name
        let change: Int
        let workspace: String?
    }

    func afterPastingCutRows() -> Selection {
        if isOutlineMode { return selection() }
        let end = NSMaxRange(selectedRange())
        let last = lines[line(at: end)]
        return Selection(outline.rows[last.row].id, end - last.start)
    }

    func restoreCutRows(from board: NSPasteboard) throws -> Bool {
        guard let cut = pendingCut, cut.board == board.name, cut.change == board.changeCount,
              cut.workspace == workspaceID, cut.caret.outline == isOutlineMode,
              selectedRanges.count == 1, cut.destination == selectedRange(),
              let original = cut.original else { return false }
        // Undo still owns the original. Subsequent typing must not mutate it.
        let tree = try original.copying()
        visibility.restoreFolds(cut.folds)
        replaceTree(tree, at: cut.caret, name: "붙여넣기", restoringIDs: cut.ids)
        return true
    }
}
