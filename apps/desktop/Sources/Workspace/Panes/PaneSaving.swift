import AppKit

private extension PaneWorkspace {
    func host(of session: DocumentSession) -> WorkspaceWindow? {
        guard let (window, tab) = owner(of: session.id),
              window.panes.contents[tab]?.session === session else { return nil }
        return window
    }
}

@MainActor
final class PaneSaves {
    var tasks = [String: Task<Void, Never>]()
    var failures = [String: Error]()
    private(set) var delayed = Set<String>()
    private var indicators = [String: Task<Void, Never>]()

    // A pending write may outlive its original tab or be followed by another pending edit.
    func watch(_ session: DocumentSession, in space: PaneWorkspace) {
        let id = session.id
        guard indicators[id] == nil, !delayed.contains(id), failures[id] == nil else { return }
        indicators[id] = Task { [weak self, weak space, weak session] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            indicators[id] = nil
            guard let session, session.dirty, let space, space.host(of: session) != nil else { return }
            delayed.insert(id)
            for owner in space.windows { owner.updateStatus() }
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
        let space = workspace(for: session)
        let saves = space.saves
        guard saves.tasks[id] == nil else { return }
        saves.watch(session, in: space)
        for owner in space.windows { owner.updateStatus() }
        let shared = space.access != nil && !space.sync.paused
        // The scheduling window can change workspaces or close before the write completes.
        saves.tasks[id] = Task { [weak session, weak space] in
            do { try await Task.sleep(for: shared ? .milliseconds(250) : .seconds(1)) } catch { return }
            guard !Task.isCancelled, let space else { return }
            guard let session, space.host(of: session) != nil else {
                space.saves.tasks[id] = nil
                return
            }
            var failure: Error?
            do { try await session.autosave(to: session.privateStore ?? space.store) }
            catch { failure = error }
            guard !Task.isCancelled else { return }
            space.saves.tasks[id] = nil
            guard let owner = space.host(of: session) else { return }
            if let failure {
                owner.recordFailure(failure, id: id, in: space)
                return
            }
            owner.didSave(session)
            if session.dirty { owner.scheduleAutosave(session) }
        }
    }

    func updateStatus() {
        let status = detail.status
        window?.isDocumentEdited = paneLayout.tabIDs.contains { panes.contents[$0]?.session.dirty == true }
        paneView.updateTabStatus()
        status.isHidden = current == nil
        guard let current else { return }
        let name = paneNames[current.id] ?? "제목 없음"
        if let error = saves.failures[current.id] {
            status.show("저장 실패 · 다시 시도", symbol: "exclamationmark.circle", for: current, name: name,
                        help: error.localizedDescription, warning: .systemRed)
        } else if current.dirty {
            let symbol = saves.delayed.contains(current.id) ? "clock" : "internaldrive"
            status.show("저장 대기 중", symbol: symbol, for: current, name: name, help: "지금 저장 (⌘S)")
        } else if current.isPrivateTab && activeEntry == nil {
            status.show("나만 볼 수 있음", symbol: "internaldrive", for: current, name: name,
                        help: "워크스페이스 최상위에 저장… (⌘S)")
        } else if current.isPrivateTab && activeEntry?.isDraft == true {
            status.show("초안 자동 저장됨", symbol: "internaldrive", for: current, name: name,
                        help: "나만 보는 일반 문서로 저장 (⌘S)")
        } else if canEdit {
            status.show("이 Mac에 저장됨", symbol: "internaldrive", for: current, name: name, help: "지금 저장 (⌘S)")
        } else {
            status.show("보기 전용", symbol: "lock", for: current, name: name,
                        help: "이 문서에 편집 권한이 없습니다.", enabled: false)
        }
    }

    private func recordFailure(_ error: Error, id: String, in space: PaneWorkspace) {
        space.saves.clearDelay(id)
        space.saves.failures[id] = error
        for owner in space.windows {
            owner.updateStatus()
            owner.paneView.render(in: owner)
        }
    }

    func saveCurrent(commitInput: Bool = true) throws {
        if let current { try saveSession(current, commitInput: commitInput) }
    }

    func saveSession(_ session: DocumentSession, commitInput: Bool = true) throws {
        if commitInput { session.editor.finishComposition() }
        let space = workspace(for: session)
        space.saves.cancel(session.id)
        guard session.dirty else { return }
        do {
            try session.save(to: session.privateStore ?? space.store)
            didSave(session)
        } catch {
            recordFailure(error, id: session.id, in: space)
            if current !== session {
                if let (owner, tab) = space.owner(of: session.id, preferring: self), owner === self {
                    activateTab(tab)
                } else if case WorkspaceStoreError.conflict = error {
                    let title = space.names[session.id] ?? "문서"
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
        let space = workspace(for: session)
        space.recordRevision(session)
        if session.isPrivateTab { space.privateSync.wake() }
        let saves = space.saves
        if !session.dirty { saves.clearDelay(session.id) }
        let recovered = saves.failures.removeValue(forKey: session.id) != nil
        for owner in space.windows {
            if recovered { owner.paneView.render(in: owner) }
            owner.updateStatus()
            if owner.current === session {
                if !session.dirty { owner.detail.status.pulse() }
                if !session.isPrivateTab { owner.detail.presence.committed() }
            }
            if owner.space === space && !space.store.hasPendingWrite { owner.updateNavigation() }
        }
    }
}
