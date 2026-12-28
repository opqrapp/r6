import AppKit

extension WorkspaceWindow {
    // Stage every view before retiring the old session, including tabs in detached windows.
    func replaceViews(with next: DocumentSession, replacing session: DocumentSession? = nil,
                      resetting target: UUID? = nil, in source: PaneWorkspace? = nil) throws {
        let source = source ?? space
        guard let previous = session ?? panes.session(for: next.id, in: source), previous !== next else { return }
        let originals = panes.contents.filter { $0.value.session === previous }
        guard !originals.isEmpty else { return }
        let active = originals.first { $0.value.editor === previous.editor }?.key
        var replacements = [UUID: PaneContent]()
        for tab in originals.keys {
            replacements[tab] = try PaneContent(next, space: source, copying: replacements.values.first)
        }
        // Close temporary find expansions before copying the user's folds and focus.
        let owners = paneWindows.filter { owner in
            owner.paneLayout.tabIDs.contains { originals[$0] != nil }
        }
        let focused = owners.filter { $0.current === previous && $0.window?.firstResponder === $0.editor }
        for owner in owners where owner.current === previous { owner.invalidateFindPreview() }
        for (tab, original) in originals where tab != target {
            if let replacement = replacements[tab] {
                restorePosition(from: original.editor, in: replacement.editor)
            }
        }
        for owner in focused { owner.window?.makeFirstResponder(nil) }
        for tab in originals.keys { panes.release(tab) }
        for owner in owners {
            for tab in owner.paneLayout.tabIDs {
                if let content = replacements[tab] { owner.attach(content, at: tab) }
            }
            if owner.current === next {
                owner.applyLayout(owner.paneLayout, focusEditor: focused.contains(owner), replacing: true)
            } else {
                owner.paneView.render(in: owner)
                owner.updateStatus()
            }
        }
        if let active, let replacement = replacements[active] { next.activate(replacement.editor) }
        assert(next.editors.count == originals.count)
    }
}
