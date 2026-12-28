import AppKit

struct CommentAgentRun: Decodable, Equatable, Sendable {
    enum Status: String, Decodable {
        case queued, running, failed
    }

    let id: String
    let messageID: String
    let agentID: String
    let name: String
    let status: Status

    var isValid: Bool {
        [id, messageID, agentID].allSatisfy { UUID(uuidString: $0)?.uuidString == $0 }
            && (1...180).contains(name.utf8.count) && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    var title: String {
        switch status {
        case .queued: "\(name) · 답변 대기 중"
        case .running: "\(name) · 답변 작성 중"
        case .failed: "\(name) · 답변 실패"
        }
    }

    func matches(_ message: CommentMessage, in thread: CommentThread, members: [CommentMember]) -> Bool {
        guard messageID == message.id, let revision = message.agentRevisions?[agentID] else { return false }
        // The reply uses the run ID and can arrive before the next status poll.
        guard !thread.hasAgentReply(id: id, authorID: agentID) else { return false }
        // Polling stops after failure. A directory refresh can invalidate a cached retry.
        return members.isEmpty || members.contains { $0.userID == agentID && $0.agentRevision == revision }
    }
}

/// Runs are private to the requester. Only poll while a submitted request in this conversation is active.
@MainActor
final class CommentAgentActivity: NSObject {
    private struct Scope: Equatable {
        let binding: SyncBinding
        let document: String
        let thread: String
        let request: String
    }

    private weak var comments: WorkspaceComments?
    private var scope: Scope?
    private var task: Task<Void, Never>?
    private var runs = [CommentAgentRun]()
    private var retrying: String?
    private var error: String?
    var onChange: (() -> Void)?

    func observe(_ thread: CommentThread?, in comments: WorkspaceComments) {
        guard let thread, !thread.resolved, !thread.deleted, let endpoint = comments.agentEndpoint,
              let request = thread.messages.last(where: {
                  $0.authorID == comments.userID && $0.delivery == .sent && !$0.deleted && !$0.edited
                      && $0.agentRevisions != nil
              }) else { stop(); return }
        let scope = Scope(binding: endpoint.binding, document: thread.documentID, thread: thread.id, request: request.id)
        guard self.scope != scope || self.comments !== comments else { return }
        stop()
        self.scope = scope
        self.comments = comments
        load()
    }

    func stop() {
        task?.cancel()
        task = nil
        scope = nil
        runs.removeAll()
        retrying = nil
        error = nil
    }

    private func load(retry id: String? = nil) {
        guard let scope, let endpoint = comments?.agentEndpoint, endpoint.binding == scope.binding else { return }
        task?.cancel()
        retrying = id
        error = nil
        task = Task { [weak self, weak comments] in
            do {
                if let id { try await endpoint.retryAgentRun(id) }
                while !Task.isCancelled, self != nil, comments?.agentEndpoint?.binding == scope.binding {
                    let updates = try await endpoint.agentRuns(document: scope.document, thread: scope.thread)
                    try Task.checkCancellation()
                    guard comments?.agentEndpoint?.binding == scope.binding else { return }
                    if self?.runs != updates || self?.retrying != nil {
                        self?.runs = updates
                        self?.retrying = nil
                        self?.onChange?()
                    }
                    guard updates.contains(where: { $0.status != .failed }) else { return }
                    try await Task.sleep(for: .seconds(2))
                }
            } catch SyncFailure.rejected(404) {
                // A direct share can show earlier replies without granting access to agent runs.
                guard !Task.isCancelled else { return }
                self?.runs = []
                self?.retrying = nil
                self?.onChange?()
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = self?.retrying == nil ? "AI 답변 상태를 확인할 수 없습니다" : "AI 답변을 다시 요청하지 못했습니다"
                self?.retrying = nil
                self?.onChange?()
            }
        }
    }

    func rows(for message: CommentMessage, in thread: CommentThread, members: [CommentMember]) -> [NSView] {
        guard error == nil, message.authorID == comments?.userID,
              message.delivery == .sent, !message.edited, !message.deleted else { return [] }
        return runs.compactMap { run in
            guard run.matches(message, in: thread, members: members) else { return nil }
            let text = retrying == run.id ? "\(run.name) · 다시 요청 중" : run.title
            return row(text, failed: run.status == .failed, id: run.id)
        }
    }

    var warning: NSView? {
        error.map { row($0, failed: true, id: nil) }
    }

    private func row(_ text: String, failed: Bool, id: String?) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = text
        label.font = .r6Font(ofSize: 12, weight: .medium)
        label.textColor = failed ? .systemOrange : .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [label])
        if failed {
            let title = id == nil ? "새로 고침" : "다시 시도"
            let button = WorkspaceButton(title, target: self, action: #selector(reload(_:)))
            button.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
            button.isEnabled = retrying == nil
            button.controlSize = .small
            button.font = .r6Font(ofSize: NSFont.smallSystemFontSize)
            button.setAccessibilityLabel(text + " · " + title)
            stack.addArrangedSubview(button)
        }
        return stack
    }

    @objc private func reload(_ sender: NSButton) {
        let id = sender.identifier?.rawValue
        guard retrying == nil else { return }
        if let id, !runs.contains(where: { $0.id == id && $0.status == .failed }) { return }
        load(retry: id)
        onChange?()
    }
}
