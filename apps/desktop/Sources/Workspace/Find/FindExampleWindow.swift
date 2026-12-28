#if !R6_RELEASE
import AppKit

extension WorkspaceApplication {
    @objc func openFindExample(_ sender: Any?) {
        guard let profile = WorktreeProfile.current, !profile.isSync, current != nil else { return }
        do {
            let example = try FindExample(in: profile.workspaceDirectory)
            let owner = try example.makeWindow()
            registerFindExample(owner)
            owner.showWindow(nil)
            owner.window?.makeKeyAndOrderFront(nil)
            owner.quickMove(nil)
            owner.panel.find.loadExample(pins: FindExample.pins, recent: FindExample.recent, query: FindExample.query)
        } catch {
            report(error)
        }
    }

    // These windows share the normal save/close lifecycle, never the account's workspace catalog.
    func registerFindExample(_ owner: WorkspaceWindow) {
        precondition(owner.store.findExampleTitles != nil && owner.finding.application == nil)
        owner.onClose = { [weak self, weak owner] in
            self?.findExampleWindows.removeAll { $0 === owner }
        }
        findExampleWindows.append(owner)
    }
}

extension FindExample {
    @MainActor
    func makeWindow() throws -> WorkspaceWindow {
        let lease = try WorkspaceLease(url: store.url)
        store.findExampleTitles = titles
        let owner = WorkspaceWindow(store: store)
        owner.lease = lease
        try owner.start()
        guard owner.currentID == homeID, let editor = owner.editor, let tab = owner.paneLayout.activeTab else {
            throw WorkspaceIssue("예시 회의록을 열 수 없습니다.")
        }
        owner.keepTab(tab.id)
        owner.window?.title = AppChannel.current.name + " · 검색 예시 · " + store.name
        owner.sidebar.tree.expandItem(nil, expandChildren: true)
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        let selection = (editor.string as NSString).range(of: "사용성 조사")
        guard selection.location != NSNotFound else { throw WorkspaceIssue("예시의 시작 구절을 찾을 수 없습니다.") }
        editor.setSelectedRange(selection)
        editor.scroll(.zero)
        return owner
    }
}
#endif
