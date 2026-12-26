import AppKit

@MainActor
final class PaneSaves {
    var tasks = [String: Task<Void, Never>]()
    var failures = [String: Error]()

    func cancel(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
    }
}

extension WorkspaceWindow {
    func scheduleAutosave(_ session: DocumentSession) {
        let id = session.id
        guard saves.tasks[id] == nil else { return }
        updateStatus()
        let shared = collaboration.access != nil && !syncUI.paused
        saves.tasks[id] = Task { [weak self, weak session, weak store] in
            do {
                try await Task.sleep(for: shared ? .milliseconds(250) : .seconds(1))
                guard let session, let store, self?.store === store else { return }
                try await session.autosave(to: store)
                guard let self, !Task.isCancelled, self.store === store else { return }
                self.saves.tasks[id] = nil
                self.didSave(session)
                if session.dirty { self.scheduleAutosave(session) }
            } catch {
                guard let self, !Task.isCancelled, self.store === store else { return }
                self.saves.tasks[id] = nil
                self.recordFailure(error, id: id)
            }
        }
    }

    func updateStatus() {
        let status = detail.status
        let error = currentID.flatMap { saves.failures[$0] }
        window?.isDocumentEdited = panes.contents.values.contains { $0.session.dirty }
        status.isHidden = current == nil
        status.title = error != nil ? "저장 실패 · 다시 시도" : (current?.dirty == true ? "저장 대기 중" : (canEdit ? "저장됨" : "보기 전용"))
        status.contentTintColor = error == nil ? .secondaryLabelColor : .systemRed
        status.toolTip = error?.localizedDescription ?? "지금 저장"
    }

    private func recordFailure(_ error: Error, id: String) {
        saves.failures[id] = error
        updateStatus()
        paneView.render(in: self)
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
            if current !== session, let id = panes.preferred(session.id, in: paneLayout) {
                activatePane(id)
            }
            throw error
        }
    }

    func saveAll() throws {
        for session in panes.sessions { try saveSession(session) }
    }

    private func didSave(_ session: DocumentSession) {
        recordRevision(session)
        if saves.failures.removeValue(forKey: session.id) != nil { paneView.render(in: self) }
        updateStatus()
        if current === session { detail.presence.committed() }
        if !store.hasPendingWrite { updateNavigation() }
    }
}
