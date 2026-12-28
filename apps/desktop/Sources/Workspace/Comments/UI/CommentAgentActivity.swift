import AppKit

/// Runs and proposals are private to the requester. Refresh them only in the open conversation.
@MainActor
final class CommentAgentActivity: NSObject {
    private struct Scope: Equatable {
        let binding: SyncBinding
        let document: String
        let thread: String
        let request: String
    }

    private struct Request {
        let action: CommentAgentAction
        let id: String

        func failure(_ error: Error) -> String {
            if action == .retry { return "AI 답변을 다시 요청하지 못했습니다." }
            switch error {
            case WorkspaceStoreError.conflict:
                return "문서나 제안이 바뀌었습니다. 새로 고침 후 다시 확인하세요."
            case SyncFailure.authentication, SyncFailure.rejected(403), SyncFailure.rejected(404):
                return "제안이 만료되었거나 편집 권한이 없습니다."
            case SyncFailure.storage:
                return "조직의 저장 공간이 부족합니다. 공간을 확보한 뒤 새로 고침하세요."
            case SyncFailure.size:
                return "변경 내용이 너무 큽니다. 작업을 나눠서 다시 요청하세요."
            default:
                return "제안 처리 결과를 확인할 수 없습니다. 새로 고침 후 확인하세요."
            }
        }
    }

    private weak var owner: WorkspaceWindow?
    private weak var comments: WorkspaceComments?
    private var scope: Scope?
    private var task: Task<Void, Never>?
    private var page: CommentAgentPage?
    private var pending: Request?
    private var issue: (id: String, text: String)?
    private var error: String?
    var onChange: (() -> Void)?

    func observe(_ thread: CommentThread?, in owner: WorkspaceWindow) {
        let comments = owner.syncUI.comments
        guard let thread, !thread.resolved, !thread.deleted, let endpoint = comments.agentEndpoint,
              let request = thread.messages.last(where: {
                  $0.authorID == comments.userID && $0.delivery == .sent && !$0.deleted && !$0.edited
                      && $0.agentRevisions != nil
              }) else { stop(); return }
        let scope = Scope(binding: endpoint.binding, document: thread.documentID, thread: thread.id, request: request.id)
        guard self.scope != scope || self.comments !== comments else { return }
        stop()
        self.scope = scope
        self.owner = owner
        self.comments = comments
        load()
    }

    func stop() {
        task?.cancel()
        task = nil
        scope = nil
        page = nil
        pending = nil
        issue = nil
        error = nil
    }

    private func load(_ request: Request? = nil) {
        guard let scope, let endpoint = comments?.agentEndpoint, endpoint.binding == scope.binding else { return }
        task?.cancel()
        pending = request
        error = nil
        issue = nil
        task = Task { [weak self, weak comments, weak space = owner?.space] in
            var submitting = request
            do {
                if let request {
                    try await endpoint.performAgentAction(request.action, id: request.id)
                    submitting = nil
                    if request.action == .apply { space?.sync.requestChanges() }
                }
                while !Task.isCancelled, self != nil, comments?.agentEndpoint?.binding == scope.binding {
                    let updates = try await endpoint.agentRuns(document: scope.document, thread: scope.thread)
                    try Task.checkCancellation()
                    guard comments?.agentEndpoint?.binding == scope.binding else { return }
                    if self?.page != updates || self?.pending != nil {
                        self?.page = updates
                        self?.pending = nil
                        self?.onChange?()
                    }
                    guard let interval = updates.refreshInterval else { return }
                    try await Task.sleep(for: interval)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.page = nil
                self?.pending = nil
                if let submitting { self?.error = submitting.failure(error) }
                else if case SyncFailure.rejected(404) = error {
                    // A direct share can show earlier replies without granting access to agent runs.
                    self?.error = nil
                } else { self?.error = "AI 답변 상태를 확인할 수 없습니다." }
                self?.onChange?()
            }
        }
    }

    func rows(for message: CommentMessage, in thread: CommentThread, using rows: CommentRows) -> [NSView] {
        guard let page, message.authorID == comments?.userID else { return [] }
        var views = page.runs.compactMap { run -> NSView? in
            guard run.matches(message, in: thread, members: rows.members) else { return nil }
            let text = pending?.id == run.id ? "\(run.name) · 다시 요청 중" : run.title
            return row(text, failed: run.status == .failed, id: run.id)
        }
        for proposal in page.proposals ?? [] where proposal.matches(message, in: thread, members: rows.members) {
            let controls = proposalControls(proposal)
            let warning = issue?.id == proposal.id ? issue?.text : nil
            views.append(rows.proposal(proposal, controls: controls, issue: warning))
        }
        return views
    }

    private func proposalControls(_ proposal: CommentAgentProposal) -> NSView {
        let action = pending?.id == proposal.id ? pending?.action : nil
        let accept = proposal.destructive ? "삭제·교체 적용" : "적용"
        let apply = WorkspaceButton(action == .apply ? "적용 중…" : accept,
                                    target: self, action: #selector(applyProposal(_:)))
        let reject = WorkspaceButton(action == .reject ? "거절 중…" : "거절",
                                     target: self, action: #selector(rejectProposal(_:)))
        apply.hasDestructiveAction = proposal.destructive
        if proposal.destructive { apply.contentTintColor = .systemRed }
        for button in [reject, apply] {
            button.identifier = NSUserInterfaceItemIdentifier(proposal.id)
            button.isEnabled = pending == nil
            button.controlSize = .small
            button.font = .r6Font(ofSize: NSFont.smallSystemFontSize)
            button.setAccessibilityLabel("\(proposal.name)의 제안 \(button.title)")
        }
        let controls = NSStackView(views: [reject, NSView(), apply])
        controls.spacing = 4
        return controls
    }

    @objc private func applyProposal(_ sender: NSButton) { decide(.apply, sender: sender) }
    @objc private func rejectProposal(_ sender: NSButton) { decide(.reject, sender: sender) }

    private func decide(_ action: CommentAgentAction, sender: NSButton) {
        guard let owner, let scope, pending == nil, owner.syncUI.comments === comments,
              comments?.agentEndpoint?.binding == scope.binding, sender.isDescendant(of: owner.commentUI.panel),
              !sender.isHiddenOrHasHiddenAncestor, let id = sender.identifier?.rawValue,
              let proposal = page?.proposals?.first(where: { $0.id == id }) else { return }
        do {
            try owner.checkAgentProposal(proposal, thread: scope.thread, document: scope.document, applying: action == .apply)
            load(Request(action: action, id: id))
        } catch { issue = (id, error.localizedDescription) }
        onChange?()
    }

    var warning: NSView? {
        error.map { row($0, failed: true, id: nil) }
    }

    private func row(_ text: String, failed: Bool, id: String?) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        if id != nil { label.lineBreakMode = .byTruncatingMiddle }
        label.toolTip = text
        label.font = .r6Font(ofSize: 12, weight: .medium)
        label.textColor = failed ? .systemOrange : .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        let stack = NSStackView(views: [label])
        if failed {
            let title = id == nil ? "새로 고침" : "다시 시도"
            let button = WorkspaceButton(title, target: self, action: #selector(reload(_:)))
            button.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
            button.isEnabled = pending == nil
            button.controlSize = .small
            button.font = .r6Font(ofSize: NSFont.smallSystemFontSize)
            button.setAccessibilityLabel(text + " · " + title)
            stack.addArrangedSubview(button)
        }
        return stack
    }

    @objc private func reload(_ sender: NSButton) {
        guard pending == nil else { return }
        if let id = sender.identifier?.rawValue {
            guard page?.runs.contains(where: { $0.id == id && $0.status == .failed }) == true else { return }
            load(Request(action: .retry, id: id))
        } else { load() }
        onChange?()
    }
}
