import Foundation

// Agent state is private to the initiating member and one conversation.
@MainActor
final class DiscussionAgents {
    var onChange: (() -> Void)?
    private var active: String?
    private var request: Task<Void, Never>?
    private var page: CommentAgentPage?
    private var error: String?
    private var submitting = false
    private var commands = [UInt64: String]()

    func stop() {
        request?.cancel()
        request = nil
        active = nil
        page = nil
        error = nil
        submitting = false
        commands.removeAll()
    }

    func threadID(for target: UInt64) -> String? {
        commands[target] == nil ? nil : active
    }

    // A manual refresh should expose the latest completed poll while the next one is in flight.
    func refresh(_ thread: CommentThread, source: WorkspaceComments) {
        guard !submitting, active == thread.id, let endpoint = source.agentEndpoint else { return }
        load(thread, source: source, endpoint: endpoint)
    }

    private func load(_ thread: CommentThread, source: WorkspaceComments, endpoint: SyncEndpoint,
                      action: CommentAgentAction? = nil, run: String? = nil) {
        request?.cancel()
        active = thread.id
        submitting = action != nil
        error = nil
        request = Task { [weak self, weak source] in
            do {
                guard !Task.isCancelled, source?.agentEndpoint?.binding == endpoint.binding else { return }
                if let action, let run {
                    try await endpoint.performAgentAction(action, id: run)
                    try Task.checkCancellation()
                    if action == .apply { DesktopService.shared.sync?.wake() }
                }
                while !Task.isCancelled && source?.agentEndpoint?.binding == endpoint.binding {
                    let fresh = try await endpoint.agentRuns(document: thread.documentID, thread: thread.id)
                    try Task.checkCancellation()
                    guard let self, source?.agentEndpoint?.binding == endpoint.binding else { return }
                    if page != fresh || submitting {
                        page = fresh
                        submitting = false
                        onChange?()
                    }
                    guard let interval = fresh.refreshInterval else { return }
                    try await Task.sleep(for: interval)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                submitting = false
                page = nil
                self.error = "에이전트 상태를 확인하지 못했습니다. 새로 고침 후 결과를 확인하세요."
                onChange?()
            }
        }
    }

    private func matches(_ run: some CommentAgentRequest, in thread: CommentThread,
                         source: WorkspaceComments) -> Bool {
        guard let message = thread.messages.first(where: { $0.id == run.messageID }),
              message.authorID == source.userID else { return false }
        return run.matches(message, in: thread, members: source.members(for: thread.documentID))
    }

    func perform(_ command: UInt64, target: UInt64, text: String, thread: CommentThread,
                 current: UInt64, source: WorkspaceComments) throws {
        let service = DesktopService.shared
        guard !submitting, let endpoint = source.agentEndpoint, let page,
              thread.id == active, let run = commands[target] else { throw SyncFailure.busy }
        if command == 176 {
            guard let job = page.runs.first(where: { $0.id == run }), job.status == .failed,
                  matches(job, in: thread, source: source) else { throw WorkspaceStoreError.conflict }
            load(thread, source: source, endpoint: endpoint, action: .retry, run: run)
            return
        }
        let store = try service.requireStore(organize: true)
        let apply = command == 178
        guard let library = service.library, service.number(thread.documentID) == current,
              library.access(for: endpoint.binding, at: store.url)?.isDirectShare != true,
              !store.hasPendingWrite, let proposal = page.proposals?.first(where: { $0.id == run }),
              matches(proposal, in: thread, source: source) else { throw WorkspaceStoreError.conflict }
        guard text == (apply ? "적용" : "거절") else { throw WorkspaceIssue("확인 문구를 다시 입력하세요.") }
        if apply {
            guard service.status == .synced, try store.syncVersion(thread.documentID) == proposal.base else {
                throw WorkspaceIssue("동기화 후 문서와 제안을 다시 확인하세요.")
            }
        }
        load(thread, source: source, endpoint: endpoint, action: apply ? .apply : .reject, run: run)
    }

    func rows(_ thread: CommentThread, id: UInt64, source: WorkspaceComments,
              name: String) -> [DesktopRow] {
        guard let endpoint = source.agentEndpoint, !thread.resolved, !thread.deleted,
              thread.messages.contains(where: {
                  !$0.edited && !$0.deleted && $0.authorID == source.userID &&
                  $0.delivery == .sent && $0.agentRevisions != nil
              }) else { stop(); return [] }
        if active != thread.id {
            stop()
            load(thread, source: source, endpoint: endpoint)
        }
        if submitting { return [DesktopRow("요청 처리 중", "상태 새로 고침", op: 175, a: id)] }
        var rows = [DesktopRow("에이전트 상태 새로 고침", error ?? "", op: 175, a: id)]
        commands.removeAll(keepingCapacity: true)
        guard let page else { return rows }
        for job in page.runs where matches(job, in: thread, source: source) {
            let key = DesktopService.shared.number("실행/" + job.id)
            commands[key] = job.id
            rows.append(DesktopRow(job.title, job.status == .failed ? "다시 요청" : "",
                                   op: job.status == .failed ? 176 : 0, a: key))
        }
        for proposal in page.proposals ?? [] where matches(proposal, in: thread, source: source) {
            let key = DesktopService.shared.number("제안/" + proposal.id)
            commands[key] = proposal.id
            let impact = proposal.destructive ? "삭제·교체 포함" : "본문 변경"
            rows.append(DesktopRow(proposal.name + " · " + name, thread.anchor.quote))
            rows.append(DesktopRow(name + " · " + impact + " 적용", proposal.preview, op: 178, a: key))
            rows.append(DesktopRow(name + " · 제안 거절", proposal.preview, op: 179, a: key))
        }
        return rows
    }
}
