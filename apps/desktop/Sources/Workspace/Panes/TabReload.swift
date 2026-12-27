import AppKit

extension WorkspaceWindow {
    // Reload a tab without interrupting another editor, including in a detached window.
    func replaceViews(with next: DocumentSession, replacing session: DocumentSession? = nil,
                      resetting target: UUID? = nil) throws {
        guard let (owner, tab) = panes.owner(of: session?.id ?? next.id),
              let previous = panes.contents[tab], previous.session !== next else { return }
        let replacement = try PaneContent(next)
        if target != tab { restorePosition(from: previous.editor, in: replacement.editor) }
        let active = owner.paneLayout.activeTab?.id == tab
        let focused = active && owner.window?.firstResponder === previous.editor
        if active { owner.clearFindHighlight() }
        if focused { owner.window?.makeFirstResponder(nil) }
        owner.attach(replacement, at: tab)
        if active { owner.applyLayout(owner.paneLayout, focusEditor: focused, replacing: true) }
        else { owner.paneView.render(in: owner) }
    }
}
