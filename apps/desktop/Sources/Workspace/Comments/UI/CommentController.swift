import AppKit

extension WorkspaceWindow {
    var canComment: Bool { canEdit && syncUI.comments.canPost }

    @objc func toggleComments(_ sender: Any?) { selectPanel(.comments) }
    @objc func addComment(_ sender: Any?) { commentUI.compose() }
}

@MainActor
final class CommentController: NSObject {
    private unowned let owner: WorkspaceWindow
    private var comments: WorkspaceComments { owner.syncUI.comments }
    private lazy var drafts = CommentDrafts(composer: panel.composer)
    private var document: String? { drafts.document }
    private var threads = [CommentThread]()
    private var readError: String?
    private var pendingReload = false
    private var changes = CommentChange.all
    private var filter = CommentFilter.open
    private let activity = CommentAgentActivity()
    var screen: CommentScreen { drafts.screen }
    let panel = CommentPanel()
    let shortcut: CommentShortcut
    private let popup: CommentPopup
    var isSidebarOpen: Bool { owner.isPanelVisible(.comments) }
    var isPopupOpen: Bool { !panel.isHidden && panel.isPopup }
    var isComposing: Bool { panel.composer.input.hasMarkedText() }
    var hasDrafts: Bool { isComposing || drafts.hasUnsubmittedChanges }
    var anchor: CommentAnchor? {
        guard owner.canComment else { return nil }
        return owner.editor?.selectedCommentAnchor ?? owner.editor?.currentRowCommentAnchor
    }

    init(owner: WorkspaceWindow) {
        self.owner = owner
        shortcut = CommentShortcut(owner: owner)
        popup = CommentPopup(owner: owner, panel: panel)
        super.init()
        popup.onDismiss = { [weak self] in self?.close() }
        for (button, action) in [(panel.back, #selector(back)), (panel.close, #selector(close)),
                                 (panel.expand, #selector(expand)),
                                 (panel.resolve, #selector(resolve)), (panel.retry, #selector(retry))] {
            button.target = self
            button.action = action
        }
        panel.filters.target = self
        panel.filters.action = #selector(selectFilter)
        panel.composer.onCancel = { [weak self] in self?.back() }
        panel.composer.onSubmit = { [weak self] in self?.send() }
        panel.composer.onMention = { [weak self] in self?.comments.refreshMembers() }
        panel.onRead = { [weak self] in self?.readIfVisible() }
        panel.onShowMore = { [weak self] in self?.render() }
        activity.onChange = { [weak self] in
            guard let self else { return }
            render(scrollToEnd: panel.atEnd)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(readIfVisible),
                                               name: NSWindow.didBecomeKeyNotification, object: owner.window)
    }

    func commentsChanged(_ change: CommentChange) {
        editingAccessChanged()
        scheduleReload(change)
    }

    func transferDrafts(to target: CommentController, documents: Set<String>?) -> Bool {
        guard comments === target.comments else { return false }
        return drafts.transfer(to: target.drafts, documents: documents)
    }

    func showDocument() {
        let switched = drafts.workspace != owner.store.id
        if switched || document != owner.currentID {
            if isPopupOpen { hide() }
            drafts.visit(workspace: owner.store.id, document: owner.currentID)
            panel.findHit = nil
            filter = .open
            panel.startAtTop()
        }
        if owner.window?.isKeyWindow == true || owner.paneWindows.count == 1 {
            comments.showDocument(owner.currentID)
        }
        shortcut.canComment = owner.canComment
        shortcut.observe(owner.editor, in: owner.detail.body)
        popup.observeEditor()
        owner.editor?.onOpenComment = { [weak self] id, position in
            self?.open(id, fromText: true, near: position)
        }
        if switched {
            changes = .all
            pendingReload = false
            if owner.store.hasPendingWrite {
                threads.removeAll()
                scheduleReload(.all)
            } else { reload() }
        } else { render() }
    }

    func editingAccessChanged() {
        guard drafts.workspace == owner.store.id, shortcut.canComment != owner.canComment else { return }
        shortcut.canComment = owner.canComment
        shortcut.reposition()
        if !owner.canComment {
            let input = panel.composer.input
            if input.hasMarkedText() { input.unmarkText() }
            if owner.window?.firstResponder === input { owner.window?.makeFirstResponder(owner.editor) }
            // Retain private drafts while the conversation remains readable.
            switch screen {
            case .new:
                back()
                return
            case .edit(let id, _): drafts.show(.thread(id))
            case .thread, .list: break
            }
        }
        render()
    }

    private func scheduleReload(_ change: CommentChange) {
        changes.include(change)
        guard !pendingReload else { return }
        pendingReload = true
        Task { [weak self, weak owner, store = owner.store] in
            await store.waitForPendingWrite()
            guard let self, owner?.store === store, pendingReload else { return }
            reload()
        }
    }

    @objc private func readIfVisible() {
        guard isSidebarOpen || isPopupOpen, !panel.isHidden, owner.window?.isKeyWindow == true, panel.atEnd,
              case .thread(let id) = screen, threads.contains(where: { $0.id == id && $0.unread }) else { return }
        do { try comments.markRead(id) }
        catch { readError = error.localizedDescription }
    }

    private func reload(scrollToEnd: Bool = false) {
        pendingReload = false
        do {
            try changes.apply(to: &threads, from: comments)
            if changes != .status { drafts.refreshEdit(in: threads, from: comments) }
            changes = .status
            readError = nil
        } catch {
            threads = []
            changes = .all
            readError = error.localizedDescription
        }
        if let id = screen.threadID, readError == nil, !screen.hasTarget(in: threads.first { $0.id == id }) {
            if isPopupOpen { hide() }
            drafts.show(.list)
            filter = .open
            panel.startAtTop()
            owner.window?.makeFirstResponder(owner.editor)
        }
        render(scrollToEnd: scrollToEnd || (screen.threadID != nil && panel.atEnd))
        readIfVisible()
    }

    private func display(_ next: CommentScreen, focus: Bool = true, initial: CommentDraft = CommentDraft(),
                         discardCurrent: Bool = false, warning: String? = nil, match: FindHit? = nil) {
        if next != .list { owner.detail.presence.interact() }
        if screen != next {
            drafts.show(next, initial: initial, discardCurrent: discardCurrent)
            panel.startAtTop()
        }
        panel.isHidden = false
        shortcut.isHidden = true
        // Move the same input between hosts to keep selection, undo and unsent mentions.
        let host: NSView = panel.isPopup ? owner.detail : owner.panelHost(.comments)
        if panel.superview !== host { host.addSubview(panel) }
        if panel.isPopup {
            let symbol = owner.sidebarLayout.side(of: .comments) == .left ? "sidebar.left" : "sidebar.right"
            panel.expand.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        } else if !isSidebarOpen {
            owner.showPanel(.comments)
        }
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        panel.findHit = match
        render(scrollToEnd: true, warning: warning)
        if focus && !panel.composer.isHidden {
            owner.window?.makeFirstResponder(panel.composer.input)
        } else { owner.window?.makeFirstResponder(owner.editor) }
    }

    func setSidebarVisible(_ visible: Bool) {
        guard visible else {
            if !panel.isHidden && !panel.isPopup { dismiss() }
            return
        }
        // An explicit thread or popup expansion already chose its own screen.
        guard panel.isHidden || panel.isPopup else { return }
        popup.detach()
        filter = threads.contains(where: \.unread) ? .inbox : .open
        panel.startAtTop()
        display(.list)
    }

    @objc private func expand() {
        guard isPopupOpen else { return }
        panel.prepareToExpand()
        popup.detach()
        display(screen)
    }

    private func hide() {
        activity.stop()
        panel.quote = nil
        panel.findHit = nil
        panel.isHidden = true
        popup.detach()
    }

    @objc private func close() {
        if isSidebarOpen { owner.hidePanel(.comments) }
        else { dismiss() }
    }

    private func dismiss() {
        let focused = (owner.window?.firstResponder as? NSView)?.isDescendant(of: panel) == true
        hide()
        drafts.show(.list)
        if focused { owner.window?.makeFirstResponder(owner.editor) }
        render()
    }

    @objc private func back() {
        if case .new = screen { filter = .open }
        if case .edit(let thread, _) = screen {
            display(.thread(thread), discardCurrent: true)
            return
        }
        if isPopupOpen { close() }
        else { display(.list) }
    }

    @objc private func retry() {
        guard owner.canComment else { return }
        comments.retry()
        reload()
    }

    @objc private func selectFilter() {
        filter = CommentFilter(rawValue: panel.filters.selectedSegment) ?? .open
        panel.startAtTop()
        render()
    }

    func compose() {
        guard let editor = owner.editor, let anchor, document != nil else { NSSound.beep(); return }
        if !isSidebarOpen {
            // The keyboard command can refer to a selection scrolled out of view.
            let position = editor.commentPosition(for: anchor)
            if position == nil { editor.scrollRangeToVisible(editor.selectedRange()) }
            popup.attach(to: anchor, near: position)
        }
        resume(anchor)
    }

    func resume(_ anchor: CommentAnchor) {
        guard owner.canComment else { return }
        filter = .open
        display(.new(anchor))
    }

    func revealMatch(_ hit: FindHit, thread: String) {
        changes = .all
        reload()
        open(thread, match: hit)
        panel.scrollToFindHit()
    }

    func clearFindHit() {
        guard panel.findHit != nil else { return }
        panel.findHit = nil
        render()
    }

    func open(_ threadID: String, fromText: Bool = false, near position: CommentPosition? = nil, match: FindHit? = nil) {
        guard let thread = threads.first(where: { $0.id == threadID }) else { return }
        do {
            let previous = filter
            if thread.documentID != document {
                try owner.openDocument(thread.documentID)
                filter = previous
            }
            if thread.unread { try comments.markRead(threadID) }
            if fromText, !isSidebarOpen { popup.attach(to: thread.anchor, near: position) }
            else { popup.detach() }
            // A click in the text already placed the caret. Leave it ready for typing.
            if fromText, !panel.isHidden, screen == .thread(threadID) {
                popup.reposition()
                return
            }
            display(.thread(threadID), focus: !fromText, match: match)
            if !fromText { owner.editor?.revealComment(thread.anchor) }
        } catch { owner.showError(error) }
    }

    private func send() {
        guard owner.canComment, let document, owner.currentID == document, owner.store.id == drafts.workspace else { return }
        let draft = panel.composer.draft
        let body = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let agents = try draft.selectedAgents()
            let id: String
            switch screen {
            case .list: return
            case .new(let anchor):
                try owner.saveCurrent()
                guard owner.editor?.hasCommentTarget(anchor, requireAll: true) == true else {
                    throw WorkspaceIssue("원문이 바뀌어 위치를 찾지 못했습니다. 본문에서 다시 선택해 주세요.")
                }
                id = try comments.add(documentID: document, anchor: anchor, body: body,
                                      mentions: draft.mentions, mentionRanges: draft.submittedRanges, agentRevisions: agents)
            case .thread(let thread):
                try comments.reply(to: thread, body: body, mentions: draft.mentions,
                                   mentionRanges: draft.submittedRanges, agentRevisions: agents)
                id = thread
            case .edit(let thread, let message):
                if drafts.hasChanges(draft) {
                    try comments.edit(message, in: thread, body: body, mentions: draft.mentions,
                                      mentionRanges: draft.submittedRanges, agentRevisions: agents)
                }
                id = thread
            }
            drafts.show(.thread(id), discardCurrent: true)
            reload(scrollToEnd: true)
            if !panel.composer.isHidden { owner.window?.makeFirstResponder(panel.composer.input) }
        } catch { owner.showError(error) }
    }

    func manage(_ action: CommentAction, messageID: String, in id: String) {
        guard owner.canComment, screen == .thread(id),
              let thread = threads.first(where: { $0.id == id && $0.documentID == document }),
              let message = thread.messages.first(where: { $0.id == messageID }),
              message.authorID == comments.userID, !message.deleted,
              action == .discard ? message.discardID != nil : message.delivery == .sent else { return }
        switch action {
        case .edit:
            let draft = comments.editDraft(for: message, document: thread.documentID)
            let restored = draft.mentions.count == message.mentions.count
            if !restored && comments.members.isEmpty {
                comments.refreshMembers()
                render(warning: "멘션을 확인하려면 동기화를 재개한 뒤 다시 수정하세요.")
                return
            }
            display(.edit(thread: id, message: messageID), initial: draft,
                    warning: restored ? nil : "확인할 수 없는 멘션은 저장할 때 해제됩니다.")
        case .delete, .discard:
            guard action.confirmDeletion(), owner.canComment, screen == .thread(id) else { return }
            do {
                if action == .delete { try comments.delete(messageID, in: id) }
                else if let failed = message.discardID { try comments.discardFailedOperation(failed, in: id) }
                reload()
            } catch { owner.showError(error) }
        }
    }

    @objc private func resolve() {
        guard owner.canComment, case .thread(let id) = screen,
              let thread = threads.first(where: { $0.id == id }) else { return }
        do {
            try comments.resolve(id, resolved: !thread.resolved)
            reload()
            if thread.resolved { filter = .open; display(.thread(id)) }
            else { back() }
        } catch { owner.showError(error) }
    }

    func reveal(_ anchor: CommentAnchor) {
        owner.detail.presence.interact()
        guard owner.editor?.revealComment(anchor) == true else { NSSound.beep(); render(); return }
        owner.window?.makeFirstResponder(owner.editor)
    }

    private func render(scrollToEnd: Bool = false, warning: String? = nil) {
        let personal = threads.count(where: \.unread)
        let here = threads.filter { $0.documentID == document }
        var anchors = [String: CommentAnchor]()
        for thread in here where !thread.resolved && !thread.deleted { anchors[thread.id] = thread.anchor }
        owner.rail.updateComments(open: anchors.count, unread: personal)
        if case .new(let anchor) = screen { anchors["draft"] = anchor }
        owner.editor?.setCommentHighlights(anchors, active: screen.threadID ?? "draft")
        guard !panel.isHidden else { return }
        let selected = here.first { $0.id == screen.threadID }
        activity.observe(owner.canComment ? selected : nil, in: comments)
        let content = CommentContent(owner: owner, panel: panel, drafts: drafts, filter: filter, threads: threads,
                                     activity: activity)
        content.show(here: here, unread: personal, readError: warning ?? readError, scrollToEnd: scrollToEnd)
        popup.reposition()
    }
}
