import AppKit

@MainActor
final class PaneSaves {
    var tasks = [String: Task<Void, Never>]()
    var failures = [String: Error]()
    private(set) var delayed = Set<String>()
    private var indicators = [String: Task<Void, Never>]()

    // A pending write may outlive its original tab or be followed by another pending edit.
    func watch(_ session: DocumentSession, in panes: WorkspacePanes) {
        let id = session.id
        guard indicators[id] == nil, !delayed.contains(id), failures[id] == nil else { return }
        indicators[id] = Task { [weak self, weak panes, weak session] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            indicators[id] = nil
            guard let session, session.dirty, let primary = panes?.primary,
                  panes?.session(for: id) === session else { return }
            delayed.insert(id)
            for owner in primary.paneWindows { owner.updateStatus() }
        }
    }

    func clearDelay(_ id: String) {
        indicators.removeValue(forKey: id)?.cancel()
        delayed.remove(id)
    }

    func cancel(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        clearDelay(id)
    }
}

extension WorkspaceWindow {
    func scheduleAutosave(_ session: DocumentSession) {
        let id = session.id
        guard saves.tasks[id] == nil else { return }
        saves.watch(session, in: panes)
        for owner in paneWindows { owner.updateStatus() }
        let shared = collaboration.access != nil && !syncUI.paused
        // The scheduling window may be gone by the time the tab reaches its destination.
        saves.tasks[id] = Task { [weak panes, weak session, weak store] in
            do {
                try await Task.sleep(for: shared ? .milliseconds(250) : .seconds(1))
                guard let session, let store, panes?.primary?.store === store else { return }
                try await session.autosave(to: store)
                guard let owner = panes?.primary, !Task.isCancelled, owner.store === store else { return }
                owner.saves.tasks[id] = nil
                owner.didSave(session)
                if session.dirty { owner.scheduleAutosave(session) }
            } catch {
                guard let owner = panes?.primary, !Task.isCancelled, owner.store === store else { return }
                owner.saves.tasks[id] = nil
                owner.recordFailure(error, id: id)
            }
        }
    }

    func updateStatus() {
        let status = detail.status
        let error = currentID.flatMap { saves.failures[$0] }
        window?.isDocumentEdited = paneLayout.panes.contains { panes.contents[$0]?.session.dirty == true }
        status.isHidden = current == nil
        status.title = error != nil ? "저장 실패 · 다시 시도" : (current?.dirty == true ? "저장 대기 중" : (canEdit ? "저장됨" : "보기 전용"))
        status.contentTintColor = error == nil ? .secondaryLabelColor : .systemRed
        status.toolTip = error?.localizedDescription ?? "지금 저장"
    }

    private func recordFailure(_ error: Error, id: String) {
        saves.clearDelay(id)
        saves.failures[id] = error
        for owner in paneWindows {
            owner.updateStatus()
            owner.paneView.render(in: owner)
        }
    }

    func saveCurrent(commitInput: Bool = true) throws {
        if let current { try saveSession(current, commitInput: commitInput) }
    }

    func saveSession(_ session: DocumentSession, commitInput: Bool = true) throws {
        if commitInput { session.editor.finishComposition() }
        saves.cancel(session.id)
        guard session.dirty else { return }
        do {
            try session.save(to: store)
            didSave(session)
        } catch {
            recordFailure(error, id: session.id)
            if current !== session {
                if let id = panes.preferred(session.id, in: paneLayout) {
                    activatePane(id)
                } else if case WorkspaceStoreError.conflict = error {
                    let title = paneNames[session.id] ?? "문서"
                    throw WorkspaceIssue("다른 창의 ‘\(title)’에 저장 충돌이 있습니다. 해당 창에서 다시 저장해 주세요.")
                }
            }
            throw error
        }
    }

    func saveAll() throws {
        for session in panes.sessions { try saveSession(session) }
    }

    func didSave(_ session: DocumentSession) {
        if !session.dirty { saves.clearDelay(session.id) }
        let recovered = saves.failures.removeValue(forKey: session.id) != nil
        for owner in paneWindows {
            owner.recordRevision(session)
            if recovered { owner.paneView.render(in: owner) }
            owner.updateStatus()
            if owner.current === session { owner.detail.presence.committed() }
            if !store.hasPendingWrite { owner.updateNavigation() }
        }
    }
}
