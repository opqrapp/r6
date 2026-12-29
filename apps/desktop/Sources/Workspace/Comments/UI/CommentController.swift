import AppKit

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
    private lazy var panes = DocumentCommentPanes(owner: owner)
    private var activeTab: UUID?
    let inbox = CommentInbox(frame: .zero)
    private let activity = CommentAgentActivity()
    var screen: CommentScreen { drafts.screen }
    let panel = CommentPanel()
    let shortcut: SelectionFormatController
    private let popup: CommentPopup
    private lazy var margin = CommentMargin(owner: owner)
    var isDocumentOpen: Bool { panes.current != nil }
    var isPopupOpen: Bool { !panel.isHidden && panel.isPopup }
    var isComposing: Bool { panel.composer.input.hasMarkedText() }
    var hasDrafts: Bool { isComposing || drafts.hasUnsubmittedChanges }
    var anchor: CommentAnchor? { owner.currentCommentAnchor }
    func hasDrafts(workspace: String, documents: Set<String>) -> Bool {
        drafts.hasUnsubmittedChanges(workspace: workspace, documents: documents)
    }

    init(owner: WorkspaceWindow) {
        self.owner = owner
        shortcut = SelectionFormatController(owner: owner)
        popup = CommentPopup(owner: owner, panel: panel)
        super.init()
        popup.onDismiss = { [weak self] in self?.close() }
        for (button, action) in [(panel.back, #selector(back)), (panel.close, #selector(close)),
                                 (panel.expand, #selector(expand)),
                                 (panel.resolve, #selector(resolve)), (panel.retry, #selector(retry))] {
            button.target = self
            button.action = action
        }
        inbox.isHidden = true
        inbox.onOpen = { [weak owner] thread, message in
            owner?.openInboxItem(thread: thread, message: message)
        }
        panel.composer.onCancel = { [weak self] in
            guard let self, !panel.collapseReply(in: screen) else { return }
            back()
        }
        popup.onPlacementChange = { [weak self] in self?.render() }
        panel.composer.onSubmit = { [weak self] in self?.send() }
        panel.composer.onMention = { [weak self] in self?.comments.refreshMembers() }
        panel.onRead = { [weak self] in self?.readIfVisible() }
        panel.onCollapseResolved = { [weak self] in self?.showList() }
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

    func transferDrafts(to target: CommentController, moving content: PaneContent?) -> Bool {
        guard owner.panes === target.owner.panes else { return false }
        let document = content.map { (workspace: $0.space.store.id, id: $0.session.id) }
        return drafts.transfer(to: target.drafts, document: document)
    }

    func showDocument() {
        let switched = panes.switchLog(to: comments) || drafts.workspace != owner.store.id
        if switched || document != owner.currentID || activeTab != owner.paneLayout.activeTab?.id {
            panes.remember(activeTab, panel: panel, screen: screen)
            if switched {
                inbox.update(threads: [], names: [:], error: nil)
                threads = owner.space.cachedThreads(privateTab: owner.current?.isPrivateTab == true)
            }
            hide()
            activeTab = owner.paneLayout.activeTab?.id
            drafts.visit(workspace: owner.store.id, document: owner.currentID)
            panes.restore(drafts, panel: panel, threads: threads)
        }
        if owner.window?.isKeyWindow == true || owner.paneWindows.count == 1 {
            comments.showDocument(owner.currentID)
        }
        shortcut.canComment = owner.canComment
        shortcut.observe(owner.editor, in: owner.detail.body)
        owner.configureRowRequests()
        popup.observeEditor()
        owner.editor?.onOpenComment = { [weak self] hit in
            // Overlapping underlines need the full list so every discussion is reachable.
            self?.open(hit.id, fromText: !hit.overlaps, near: hit.position)
        }
        if switched {
            changes = .all
            pendingReload = false
            if owner.store.hasPendingWrite {
                updateTiles()
                scheduleReload(.all)
            } else { reload() }
        } else { render() }
    }

    func editingAccessChanged() {
        owner.configureRowRequests()
        guard drafts.workspace == owner.store.id, shortcut.canComment != owner.canComment else { return }
        shortcut.canComment = owner.canComment
        shortcut.reposition()
        if !owner.canComment {
            panel.endEditingForReadOnly(returningTo: owner.editor)
            if case .new = screen { back(); return }
            if case .edit(let id, _) = screen { drafts.show(.thread(id)) }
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
        guard owner.finding.tabs == nil, owner.finding.preview == nil,
              isDocumentOpen || isPopupOpen, !panel.isHidden, owner.window?.isKeyWindow == true, panel.atEnd,
              case .thread(let id) = screen, threads.contains(where: { $0.id == id && panel.showsUnread($0) }) else { return }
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
        owner.space.publishThreads(threads, privateTab: owner.current?.isPrivateTab == true)
        if let id = screen.threadID, readError == nil, !screen.hasTarget(in: threads.first { $0.id == id }) {
            if isPopupOpen { hide() }
            drafts.show(.list)
            panel.startAtTop()
            owner.window?.makeFirstResponder(owner.editor)
        }
        render(scrollToEnd: scrollToEnd || (screen.threadID != nil && panel.atEnd))
        readIfVisible()
    }

    private func display(_ next: CommentScreen, focus: Bool = true, initial: CommentDraft = CommentDraft(),
                         discardCurrent: Bool = false, warning: String? = nil, match: FindHit? = nil,
                         message: String? = nil) {
        if next != .list { owner.detail.presence.interact() }
        if screen != next {
            drafts.show(next, initial: initial, discardCurrent: discardCurrent)
            if panel.isPopup { panel.startAtTop() }
        }
        panel.isHidden = false
        shortcut.dismiss()
        // Move the same input between hosts to keep selection, undo and unsent mentions.
        if panel.isPopup {
            panel.autoresizingMask = []
            if panel.superview !== owner.detail { owner.detail.addSubview(panel) }
        } else {
            panes.expand()
            updateTiles()
        }
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        panel.findHit = match
        panel.inboxMessage = message
        render(scrollToEnd: focus && next != .list, warning: warning)
        panel.focusInput(focus, returningTo: owner.editor)
    }

    func toggleDocument() {
        guard document != nil else { return }
        if isPopupOpen { expand() }
        else if isDocumentOpen { close() }
        else { showList() }
    }

    func showList() {
        guard document != nil else { return }
        popup.detach()
        display(.list)
    }

    func reply(to id: String) {
        guard owner.canComment, !isComposing, isDocumentOpen, !panel.isPopup,
              owner.currentID == document, owner.store.id == drafts.workspace,
              threads.contains(where: { $0.id == id && $0.documentID == document && !$0.resolved && !$0.deleted })
        else { return }
        display(.thread(id))
    }

    func closeInactive(_ id: UUID) {
        guard id != activeTab else { return }
        panes.close(id)
        updateTiles()
    }

    @objc func expand() {
        guard isPopupOpen else { return }
        let typing = owner.window?.firstResponder === panel.composer.input
        panel.list.transfer(panel)
        popup.detach()
        display(screen, focus: typing, match: panel.findHit, message: panel.inboxMessage)
        if !typing && panel.pages.transferred == nil { panel.scrollToSelected() }
    }

    private func hide() {
        activity.stop()
        panel.endReading()
        panel.clearTargets()
        panel.findHit = nil
        panel.inboxMessage = nil
        panel.clearWarning()
        panel.isHidden = true
        popup.detach()
    }

    @objc private func close() {
        if !panel.isPopup { panes.close(activeTab) }
        let focused = (owner.window?.firstResponder as? NSView)?.isDescendant(of: panel) == true
        hide()
        drafts.show(.list)
        render()
        if focused || owner.window?.firstResponder == nil { owner.window?.makeFirstResponder(owner.editor) }
    }

    @objc private func back() {
        if case .edit(let thread, _) = screen {
            display(.thread(thread), focus: false, discardCurrent: true)
            return
        }
        if isPopupOpen || screen.threadID != nil { close() }
        else { showList() }
    }

    @objc private func retry() {
        guard owner.canComment else { return }
        comments.retry()
        reload()
    }

    func resume(_ anchor: CommentAnchor, agent: CommentMention? = nil) {
        guard owner.canComment, document != nil, let editor = owner.editor else { return }
        let next = CommentScreen.new(anchor, agent: agent)
        if !editor.isHiddenOrHasHiddenAncestor && (screen != next || agent != nil) {
            // A row request quotes the caret's row without granting the context of a caret-only comment.
            popup.start(anchor, in: editor, selected: self.anchor?.segments == anchor.segments)
        }
        display(next)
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

    func open(_ threadID: String, fromText: Bool = false, near position: CommentPosition? = nil,
              match: FindHit? = nil, inboxMessage: String? = nil) {
        guard let thread = threads.first(where: { $0.id == threadID }) else { return }
        do {
            if thread.documentID != document { try owner.openDocument(thread.documentID, preview: true) }
            guard document == thread.documentID, owner.currentID == document else { return }
            let reveal = inboxMessage != nil && !thread.resolved && !isDocumentOpen
                && owner.editor?.revealComment(thread.anchor) == true
            if (fromText || reveal) && !isDocumentOpen { popup.attach(to: thread.anchor, near: position) }
            else { popup.detach() }
            if fromText, !panel.isHidden, screen == .thread(threadID) {
                if isPopupOpen { popup.reposition() }
                else { panel.scrollToSelected() }
                return
            }
            display(.thread(threadID), focus: false, match: match, message: inboxMessage)
            panel.scrollToSelected()
            if !fromText && !panel.isPopup { owner.window?.makeFirstResponder(panel) }
            if !fromText && !reveal { owner.editor?.revealComment(thread.anchor) }
            if inboxMessage != nil { panel.scrollToFindHit() }
            if panel.showsUnread(thread) && !panel.isHidden { try comments.markRead(threadID) }
        } catch { owner.showError(error) }
    }

    private func send() {
        guard owner.canComment, let document, owner.currentID == document, owner.store.id == drafts.workspace else { return }
        let draft = panel.composer.draft
        do {
            let id = try owner.submitComment(draft, for: screen, document: document, changed: drafts.hasChanges(draft))
            panel.inboxMessage = nil
            drafts.show(.thread(id), discardCurrent: true)
            if isPopupOpen && isDocumentOpen { popup.detach() }
            owner.window?.makeFirstResponder(isPopupOpen ? owner.editor : panel)
            reload(scrollToEnd: true)
        } catch let error as WorkspaceIssue where panel.composer.agent != nil {
            render(warning: error.localizedDescription)
        } catch { owner.showError(error) }
    }

    func manage(_ action: CommentAction, messageID: String, in id: String) {
        guard canAct(in: id),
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
            guard action.confirmDeletion(), canAct(in: id), document == thread.documentID else { return }
            do {
                if action == .delete { try comments.delete(messageID, in: id) }
                else if let failed = message.discardID { try comments.discardFailedOperation(failed, in: id) }
                reload()
            } catch { owner.showError(error) }
        }
    }

    private func canAct(in id: String) -> Bool {
        owner.canComment && !isComposing && !panel.isHidden && document == owner.currentID &&
            drafts.workspace == owner.store.id && screen.allowsAction(in: id, popup: panel.isPopup)
    }

    @objc private func resolve() {
        if let id = screen.threadID { resolveThread(id) }
    }

    func resolveThread(_ id: String) {
        guard canAct(in: id), let thread = threads.first(where: { $0.id == id && $0.documentID == document }) else { return }
        do {
            try comments.resolve(id, resolved: !thread.resolved)
            if !thread.resolved && screen == .thread(id) {
                if isPopupOpen { close() }
                else { drafts.show(.list) }
            }
            reload()
            if thread.resolved { display(.thread(id), focus: false); panel.scrollToSelected() }
        } catch { owner.showError(error) }
    }

    func reveal(_ anchor: CommentAnchor) {
        owner.detail.presence.interact()
        guard let editor = owner.editor, editor.revealComment(anchor) else { NSSound.beep(); render(); return }
        if isDocumentOpen && editor.isHiddenOrHasHiddenAncestor {
            close()
            editor.scrollRangeToVisible(editor.selectedRange())
        }
        owner.window?.makeFirstResponder(editor)
    }

    func updateTiles() {
        guard drafts.workspace == owner.store.id else { return }
        panes.update(threads, panel: panel, active: activeTab, drafts: drafts)
        margin.update(isDocumentOpen ? [] : threads)
        inbox.update(threads: threads, names: owner.paneNames, error: readError ?? comments.syncError)
        owner.rail.updateInbox(unread: inbox.list.items.count(where: \.unread))
    }

    private func render(scrollToEnd: Bool = false, warning: String? = nil) {
        updateTiles()
        guard !panel.isHidden else { return }
        let here = threads.filter { $0.documentID == document }
        let selected = here.first { $0.id == screen.threadID }
        activity.observe(owner.canComment ? selected : nil, in: owner)
        let content = CommentContent(owner: owner, panel: panel, drafts: drafts, activity: activity)
        content.show(here: here, readError: warning ?? readError, scrollToEnd: scrollToEnd)
        popup.reposition()
    }
}
