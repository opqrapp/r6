import Foundation

@MainActor
final class DesktopPresence {
    fileprivate var task: Task<Void, Never>?
    fileprivate var document: UInt64 = 0
    fileprivate var selection: DesktopSelection?
    fileprivate var lastEdit = -TimeInterval.infinity
    fileprivate var lastInteraction = ProcessInfo.processInfo.systemUptime
    fileprivate let map = DesktopPresenceMap()

    fileprivate func observe(_ next: DesktopSelection) {
        guard selection != next else { return }
        lastInteraction = ProcessInfo.processInfo.systemUptime
        if next.composing || next.dirty || selection.map({ $0.version != next.version }) == true {
            lastEdit = lastInteraction
        }
        selection = next
    }

    fileprivate var activity: PresenceActivity {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastInteraction < 60 else { return .idle }
        return now - lastEdit < 2 || selection?.composing == true ? .editing : .viewing
    }

    fileprivate var documentID = ""
    fileprivate var peers = [PresencePeer]()
    fileprivate var clients = [String: UInt64]()
    fileprivate var viewers = [DocumentViewer]()
    fileprivate var status = ""
    fileprivate var revision: UInt64?
    fileprivate var canEdit = false

    fileprivate func reset() {
        task?.cancel()
        task = nil
        document = 0
        documentID = ""
        selection = nil
        map.update(nil)
        lastEdit = -.infinity
        peers.removeAll()
        clients.removeAll()
        viewers.removeAll()
        revision = nil
        canEdit = false
        status = ""
    }
}

extension DesktopService {
    func stopPresence() {
        presence.reset()
    }

    func updatePresence(_ document: UInt64, data: Data) throws -> Data {
        guard document != 0, phase == .ready, !paused, sync != nil,
              let library, !library.offline, api == library.api, let space = opened,
              space.binding.account?.localOnly == false,
              library.access(for: space.binding, at: space.store.url) != nil,
              let selection = try? JSONDecoder().decode(DesktopSelection.self, from: data) else {
            stopPresence()
            return Data()
        }
        if presence.document == document, presence.task != nil {
            presence.observe(selection)
            guard let source = documents[presence.documentID] else { stopPresence(); return Data() }
            presence.map.update(source)
            guard library.accessRevision == presence.revision, !presence.peers.isEmpty else { return Data() }
            var cursors = [DesktopPeer]()
            var clients = [String: UInt64]()
            for peer in presence.peers where peer.userID != library.api.userID {
                let client = presence.clients[peer.clientID] ?? issueID()
                guard peer.location.documentID == presence.documentID,
                      let cursor = presence.map.project(peer, client: client, store: space.store) else { continue }
                clients[peer.clientID] = client
                cursors.append(cursor)
                if cursors.count == 32 { break }
            }
            presence.clients = clients
            return cursors.isEmpty ? Data() : try JSONEncoder().encode(cursors)
        }
        stopPresence()
        guard let item = try? entry(document), item.kind == .document, !item.isPrivateEntry,
              let source = documents[item.id], source.content.ids[selection.row] != nil else { return Data() }
        presence.observe(selection)
        presence.map.update(source)
        presence.document = document
        presence.documentID = item.id
        presence.status = "접속자를 확인하는 중…"
        let client = UUID().uuidString
        let workspace = space.binding.workspace
        presence.task = Task { [weak self] in
            await self?.pollPresence(client, documentID: item.id, library: library, space: space)
            // Each visit has its own client ID, so a late leave cannot end the next visit.
            Task { try? await library.api.leave(clientID: client, workspace: workspace) }
        }
        return Data()
    }

    private func pollPresence(_ client: String, documentID: String, library: WorkspaceLibrary,
                              space: OpenWorkspace) async {
        var visit = DocumentVisit()
        var failures = 0
        let workspace = space.binding.workspace
        while !Task.isCancelled, opened?.store === space.store, phase == .ready,
              api == library.api, sync != nil, !paused, !library.offline,
              let access = library.access(for: space.binding, at: space.store.url),
              let selection = presence.selection, let source = documents[documentID] {
            presence.map.update(source)
            guard let here = selection.location(client, document: documentID, ids: source.content.ids,
                                                activity: presence.activity, positions: { row in
                presence.map.saved(space.store, document: documentID, row: row)
            }) else { break }
            let revision = library.accessRevision
            let now = ProcessInfo.processInfo.systemUptime
            let request = visit.request(active: true, canEdit: access.canEdit, now: now)
            do {
                let page = try await library.api.presence(here, in: workspace, view: request)
                try Task.checkCancellation()
                guard revision == library.accessRevision else {
                    visit.refreshList()
                    continue
                }
                if let request { visit.acknowledged(request, now: now) }
                presence.canEdit = access.canEdit && page.role != .viewer
                if !presence.canEdit || request != nil {
                    presence.viewers = presence.canEdit ? page.viewers ?? [] : []
                }
                presence.peers = page.participants
                presence.revision = revision
                presence.status = ""
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                visit.refreshList()
                presence.peers.removeAll()
                presence.viewers.removeAll()
                presence.status = "접속자를 확인할 수 없습니다."
                if error as? AccountError == .authentication { break }
                failures = min(5, failures + 1)
            }
            let delay: Duration = failures == 0 ? .milliseconds(1250) : .seconds(1 << (failures - 1))
            do { try await Task.sleep(for: delay) } catch { return }
        }
        if !Task.isCancelled { stopPresence() }
    }

    func presencePanel(_ request: DesktopRequest, document: UInt64) async throws -> [DesktopRow] {
        guard request.command == 0, document != 0, document == presence.document,
              phase == .ready, !paused, sync != nil, let space = opened, let library,
              !library.offline, api == library.api,
              let access = library.access(for: space.binding, at: space.store.url) else {
            return [DesktopRow("동기화된 문서를 열어 주세요.", "비공개 초안에서는 접속 상태를 공유하지 않습니다.")]
        }
        if !presence.status.isEmpty { return [DesktopRow(presence.status)] }
        guard library.accessRevision == presence.revision else { return [DesktopRow("권한을 확인하는 중…")] }
        var seen = Set([library.api.userID])
        var rows = [DesktopRow("현재 접속자"), DesktopRow(library.profile.email, "나 · \(presence.activity.title)")]
        for peer in presence.peers where seen.insert(peer.userID).inserted {
            guard peer.location.documentID == presence.documentID else { continue }
            var detail = peer.location.activity.title
            if let client = presence.clients[peer.clientID],
               let cursor = presence.map.project(peer, client: client, store: space.store) {
                let action = presence.selection?.following == client ? "따라가기 해제" : "따라가기"
                detail += " · \(cursor.endOffset + 1)열 · \(action)"
                rows.append(DesktopRow(peer.email, detail, op: 294, a: client, b: document))
            } else {
                rows.append(DesktopRow(peer.email, detail))
            }
        }
        if access.canEdit && presence.canEdit {
            rows.append(DesktopRow("최근 열람 기록"))
            if presence.viewers.isEmpty { rows.append(DesktopRow("다른 사용자의 열람 기록이 없습니다.")) }
            for viewer in presence.viewers {
                let date = Date(timeIntervalSince1970: TimeInterval(viewer.openedAt))
                rows.append(DesktopRow(viewer.email, date.formatted(date: .abbreviated, time: .shortened)))
            }
        }
        return rows
    }
}
