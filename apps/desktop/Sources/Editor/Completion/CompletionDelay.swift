import AppKit

private let lastCompletionFade = "r6.lastCompletion"

extension OutlineEditor {
    func isPendingCompletion(_ id: UInt64) -> Bool {
        pendingCompletions[id] != nil
    }

    // Only the projection waits. Saving, syncing and Undo see the checked row immediately.
    func delayHidingCompletion(_ id: UInt64) {
        assert(hidesCompletedRows && !isPendingCompletion(id))
        let deadline = ContinuousClock.now + .milliseconds(625)
        pendingCompletions[id] = Task { [weak self] in
            do {
                try await Task.sleep(until: deadline, tolerance: .zero, clock: .continuous)
                var faded = false
                while !Task.isCancelled, let self {
                    guard self.canHideCompletion(id) else {
                        try await Task.sleep(for: .milliseconds(50))
                        continue
                    }
                    if !faded, self.fadeLastCompletion(id) {
                        faded = true
                        try await Task.sleep(for: .milliseconds(190), tolerance: .zero)
                        self.stopCompletionFade()
                        continue
                    }
                    self.hideCompletion(id)
                    return
                }
            } catch { return }
        }
    }

    private func canHideCompletion(_ id: UInt64) -> Bool {
        guard canFollow, selectionTools?.trackingSelection != true, selectionTools?.bar.editingLink != true,
              !isPreparingImagePaste, inlinePanel == nil, pageCommand == nil, !rowRequests.isOpen else { return false }
        // Moving the insertion point between keystrokes could send the rest to the next row.
        if let typing = activeTypingRow(at: ProcessInfo.processInfo.systemUptime),
           let row = outline.rows.index(ofID: id), branch(row).contains(typing) {
            return false
        }
        return true
    }

    // Undo can recycle row IDs. Drop stale work before projecting a replacement tree.
    func reconcileCompletions(in rows: OutlineRows, refreshing content: WorkspaceContent?) {
        guard !pendingCompletions.isEmpty else { return }
        let sameDocument = content == nil || content === workspace
        for (id, task) in pendingCompletions {
            if hidesCompletedRows, sameDocument, let row = rows.index(ofID: id), rows[row].style == .checked {
                continue
            }
            task.cancel()
            pendingCompletions[id] = nil
        }
    }

    private func hideCompletion(_ id: UInt64) {
        pendingCompletions[id] = nil
        guard hidesCompletedRows, !completionScopeIsEmpty, let row = outline.rows.index(ofID: id),
              outline.rows[row].style == .checked else { return }
        // A fold or a focus change can take the whole branch out of this view while waiting.
        let range = branch(row)
        guard let last = lines.last, visibleIndex(ofID: id) != nil || range.contains(lines[0].row) else { return }
        let empty = range.contains(lines[0].row) && range.contains(last.row)
        present(outline, at: selection(), motion: empty ? nil : .hideCompleted(id),
                scrollToCaret: false, reuse: .matching)
    }

    // Presenting an empty scope hides the scroll view, so finish the last fade first.
    private func fadeLastCompletion(_ id: UInt64) -> Bool {
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor, motionEnabled, let layer,
              isOutlineMode || (selectedRanges.count == 1 && selectedRange().length == 0),
              !completionScopeIsEmpty, let row = outline.rows.index(ofID: id),
              let last = lines.last else { return false }
        let range = branch(row)
        guard range.contains(lines[0].row), range.contains(last.row) else { return false }
        stopMotion()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.190
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: lastCompletionFade)
        return true
    }

    func stopCompletionFade() {
        if !pendingCompletions.isEmpty { layer?.removeAnimation(forKey: lastCompletionFade) }
    }
}
