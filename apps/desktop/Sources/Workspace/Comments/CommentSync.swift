import Foundation

/// Comment events use an independent cursor, so receiving a reply never reloads the editor.
@MainActor
final class CommentSync {
    let log: CommentStore
    let endpoint: SyncEndpoint
    var documentID: String?
    var canPost = true
    var onChange: ((CommentChange) -> Void)?
    var onMembers: (([CommentMember]) -> Void)?
    var onError: ((String?) -> Void)?
    var onAccessFailure: ((SyncFailure) -> Void)?
    private var task: Task<Void, Never>?
    private var waiting = false
    private var refreshAt = Date.distantPast
    private var refreshRequested = false

    init(log: CommentStore, endpoint: SyncEndpoint) {
        self.log = log
        self.endpoint = endpoint
    }

    func stop() {
        task?.cancel()
        task = nil
        waiting = false
    }

    func wake(refreshMembers: Bool = false) {
        if refreshMembers { refreshRequested = true }
        guard waiting || task == nil else { return }
        stop()
        task = Task { [weak self] in
            guard let self else { return }
            var backoff: Double = 1
            var wait = false
            while !Task.isCancelled {
                do {
                    if refreshRequested || refreshAt <= Date() {
                        try await checkAccess()
                        let requested = documentID
                        let permission = canPost
                        // Consume only requests made before this fetch. A later request
                        // survives the response, and a failed fetch stays due for retry.
                        refreshRequested = false
                        refreshAt = .distantPast
                        let members = try await endpoint.commentMembers(documentID: requested)
                        try await checkAccess()
                        guard documentID == requested, canPost == permission else { continue }
                        refreshAt = Date().addingTimeInterval(60)
                        onMembers?(members)
                    }
                    try await drain(wait: wait)
                    try Task.checkCancellation()
                    onError?(nil)
                    backoff = 1
                    wait = true
                } catch {
                    if Task.isCancelled { return }
                    let checks = endpoint.accessChecks
                    let check = checks?.begin(endpoint.binding.workspace)
                    let denied = await accessFailure(error)
                    var superseded = false
                    if let checks, let check { superseded = !checks.finish(check) }
                    guard !Task.isCancelled else { return }
                    if let denied {
                        // The HEAD used to confirm a missing workspace can predate rejoining it.
                        if case .rejected(404) = denied, superseded {
                            wait = false
                            refreshRequested = true
                            continue
                        }
                        task = nil
                        onAccessFailure?(denied)
                        return
                    }
                    let delay: Double
                    switch error as? SyncFailure {
                    case .busy:
                        delay = 1
                    case .rejected(404):
                        onError?("서버가 댓글을 지원하지 않거나 이 공간에 접근할 수 없습니다.")
                        delay = 60
                    default:
                        onError?("댓글 동기화 대기 · " + error.localizedDescription)
                        delay = backoff
                        backoff = min(60, backoff * 2)
                    }
                    wait = false
                    waiting = true
                    do { try await Task.sleep(for: .seconds(delay)) }
                    catch { return }
                    waiting = false
                }
            }
        }
    }

    private func accessFailure(_ error: Error) async -> SyncFailure? {
        // A server without comments also returns 404. Confirm access to an already published
        // workspace before revoking it, even if document sync has stopped on a conflict.
        switch error {
        case SyncFailure.authentication: return .authentication
        case SyncFailure.rejected(403): return .rejected(403)
        case SyncFailure.rejected(404):
            do {
                try await checkAccess()
                guard try log.store.syncCursor() > 0, try await !endpoint.exists() else { return nil }
                return .rejected(404)
            } catch SyncFailure.authentication { return .authentication }
            catch { return nil }
        default: return nil
        }
    }

    private func checkAccess() async throws {
        await log.store.waitForPendingWrite()
        try Task.checkCancellation()
        guard endpoint.binding == log.binding, !log.isLocal, endpoint.binding.account != nil else {
            throw SyncFailure.authentication
        }
        try log.ensureCurrent()
    }

    /// Pull through the actual server sequence after POST, including any interleaved replies.
    func drain(wait: Bool = false) async throws {
        var longPoll = wait
        var receipt: Int64?
        var changes = CommentChange.status
        // One reload per batch, including a partial catch-up interrupted by an error.
        defer { if changes != .status { onChange?(changes) } }
        while true {
            try await checkAccess()
            let cursor = try log.cursor()
            waiting = try longPoll && !refreshRequested && (!canPost || log.pending() == nil)
            let page = try await endpoint.comments(after: cursor, wait: waiting)
            try await checkAccess()
            waiting = false
            longPoll = false
            if !page.events.isEmpty {
                try log.receive(page.events)
                for event in page.events { changes.include(.thread(event.operation.threadID)) }
            }
            if page.hasMore { continue }
            let through = try log.cursor()
            if let receipt, receipt > through { throw SyncFailure.invalid }
            guard canPost else { return }
            guard let operation = try log.pending(readyOnly: true) else {
                if try log.pending() != nil { throw SyncFailure.busy }
                return
            }
            do {
                var outgoing = operation
                if page.supportsMentionRanges != true { outgoing.mentionRanges = nil }
                let seq = try await endpoint.submitComment(outgoing)
                guard seq > through else { throw SyncFailure.invalid }
                receipt = seq
            } catch SyncFailure.rejected(403) {
                // An editor can become a viewer while offline. Keep the draft and continue receiving.
                try await checkAccess()
                guard let onAccessFailure else { throw SyncFailure.rejected(403) }
                canPost = false
                onAccessFailure(.rejected(403))
                return
            } catch WorkspaceStoreError.conflict, SyncFailure.rejected(400), SyncFailure.size {
                try await checkAccess()
                try log.reject(operation.id)
                changes.include(.thread(operation.threadID))
            }
        }
    }
}
