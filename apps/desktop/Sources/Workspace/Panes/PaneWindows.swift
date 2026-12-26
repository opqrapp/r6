import AppKit

extension WorkspaceWindow {
    // Only the primary retains the other controllers. The session points back weakly.
    var paneWindows: [WorkspaceWindow] {
        guard let primary = panes.primary else { return [self] }
        return [primary] + primary.detachedWindows
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let editor else { return }
        current?.activate(editor)
        syncUI.comments.showDocument(currentID)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard paneWindows.count > 1 else { return }
        editor?.finishComposition()
        editor?.endTypingGroup()
    }

    /// Leaving a shared store releases only the views that did not move to another window.
    func leavePaneWindows() -> Bool {
        guard let primary = panes.primary, paneWindows.contains(where: { $0 === self }),
              let remaining = paneWindows.first(where: { $0 !== self }) else {
            return false
        }
        if primary === self {
            detachedWindows.removeAll { $0 === remaining }
            remaining.detachedWindows = detachedWindows
            detachedWindows.removeAll()
            panes.primary = remaining
            syncUI.handoff(to: remaining.syncUI)
        } else {
            primary.detachedWindows.removeAll { $0 === self }
            syncUI.stop()
        }
        for id in paneLayout.panes { panes.release(id) }
        paneLayout = PaneLayout()
        paneView.render(in: self)
        return true
    }
}
