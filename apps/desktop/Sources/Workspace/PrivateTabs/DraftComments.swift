import Foundation

extension PaneWorkspace {
    func makeDraftComments() -> WorkspaceComments {
        let log = WorkspaceComments()
        log.beforeDraftComment = { [weak self] id in
            guard let self, self.draft(id)?.kind == .document,
                  let owner = self.owner(of: id), let session = owner.window.panes.contents[owner.tab]?.session,
                  session.isPrivateTab, !session.privateActionPending else { throw SyncFailure.busy }
            try owner.window.saveSession(session)
            guard try session.privateStore?.privateRevision(id) == session.revision else {
                throw WorkspaceStoreError.conflict
            }
        }
        log.didWriteDraftComment = { [weak self] id, revision in
            guard let self else { return }
            for session in self.sessions where session.isPrivateTab && session.id == id {
                session.recordDraftRevision(revision)
                self.recordRevision(session)
            }
            self.privateSync.wake()
            self.windows.first?.findContentChanged(in: self)
        }
        log.onChange = { [weak self, weak log] change in
            guard let self, let log else { return }
            let selected = self.selectedWindows.filter { $0.current?.isPrivateTab == true }
            if selected.isEmpty {
                self.publishThreads((try? log.threads()) ?? [], privateTab: true)
            } else {
                for peer in selected { peer.commentUI.commentsChanged(change) }
            }
        }
        return log
    }

    func cachedThreads(privateTab: Bool) -> [CommentThread] {
        privateTab ? draftThreads : sync.commentThreads
    }

    func publishThreads(_ threads: [CommentThread], privateTab: Bool) {
        if privateTab { draftThreads = threads }
        else { sync.publishThreads(threads) }
        for peer in windows where (peer.space !== self && privateTab)
            || (peer.space === self && (peer.current?.isPrivateTab == true) != privateTab) {
            peer.commentUI.updateTiles()
        }
    }
}
