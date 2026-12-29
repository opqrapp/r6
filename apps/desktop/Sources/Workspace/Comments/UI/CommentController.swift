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
    var anchor: CommentAnchor? {
        guard owner.canComment else { return nil }
        return owner.editor?.selectedCommentAnchor ?? owner.editor?.currentRowCommentAnchor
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

    func transferDrafts(to target: CommentController, moving content: PaneContent?) -> Bool {
        guard owner.panes === target.owner.panes else { return false }
        let document = content.map { (workspace: $0.space.store.id, id: $0.session.id) }
        return drafts.transfer(to: target.drafts, document: document)
    }

    func showDocument() {
        let switched = drafts.workspace != owner.store.id
        var restore: CGFloat?
        if switched || document != owner.currentID || activeTab != owner.paneLayout.activeTab?.id {
            panes.remember(activeTab, panel: panel, screen: screen)
            if switched {
                inbox.update(threads: [], names: [:], error: nil)
                threads = owner.space.sync.commentThreads
            }
            hide()
            activeTab = owner.paneLayout.activeTab?.id
            drafts.visit(workspace: owner.store.id, document: owner.currentID)
            panel.startAtTop(limit: panes.current?.limit ?? 40)
            panel.showsResolved = false
            if let reading = panes.current {
                panel.showsResolved = reading.resolved
                if let id = reading.thread, threads.contains(where: { $0.id == id && $0.documentID == document }) {
                    panel.inboxMessage = reading.inboxMessage
                    drafts.show(.thread(id))
                } else if let anchor = reading.newAnchor, owner.canComment {
                    drafts.show(.new(anchor))
                }
                restore = reading.position
            }
        }
        if owner.window?.isKeyWindow == true || owner.paneWindows.count == 1 {
            comments.showDocument(owner.currentID)
        }
        shortcut.canComment = owner.canComment
        shortcut.observe(owner.editor, in: owner.detail.body)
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
        if let restore { panel.restorePosition(restore) }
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
        guard owner.finding.tabs == nil, owner.finding.preview == nil,
              isDocumentOpen || isPopupOpen, !panel.isHidden, owner.window?.isKeyWindow == true, panel.atEnd,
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
        owner.space.sync.publishThreads(threads)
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
            panel.startAtTop()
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
        render(scrollToEnd: true, warning: warning)
        if focus && !panel.composer.isHidden {
            owner.window?.makeFirstResponder(panel.composer.input)
        } else {
            owner.window?.makeFirstResponder(owner.editor?.isHiddenOrHasHiddenAncestor == true ? nil : owner.editor)
        }
    }

    func toggleDocument() {
        guard document != nil else { return }
        if isDocumentOpen { close() }
        else if isPopupOpen { expand() }
        else { showList() }
    }

    func showList() {
        guard document != nil else { return }
        // Keyboard and accessibility presses can bypass the popup's outside-click handler.
        popup.detach()
        panel.startAtTop()
        display(.list)
    }

    func closeInactive(_ id: UUID) {
        guard id != activeTab else { return }
        panes.close(id)
        updateTiles()
    }

    @objc private func expand() {
        guard isPopupOpen else { return }
        panel.prepareToExpand()
        popup.detach()
        display(screen, match: panel.findHit, message: panel.inboxMessage)
    }

    private func hide() {
        activity.stop()
        panel.quote = nil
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

    func compose() {
        guard let editor = owner.editor, let anchor, document != nil else { NSSound.beep(); return }
        if !isDocumentOpen {
            // The keyboard command can refer to a selection scrolled out of view.
            let position = editor.commentPosition(for: anchor)
            if position == nil { editor.scrollRangeToVisible(editor.selectedRange()) }
            popup.attach(to: anchor, near: position)
        }
        resume(anchor)
    }

    func resume(_ anchor: CommentAnchor) {
        guard owner.canComment else { return }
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
                popup.reposition()
                return
            }
            display(.thread(threadID), focus: !fromText, match: match, message: inboxMessage)
            if !fromText && !reveal { owner.editor?.revealComment(thread.anchor) }
            if inboxMessage != nil { panel.scrollToFindHit() }
            if thread.unread && !panel.isHidden { try comments.markRead(threadID) }
        } catch { owner.showError(error) }
    }

    private func send() {
        guard owner.canComment, let document, owner.currentID == document, owner.store.id == drafts.workspace else { return }
        let draft = panel.composer.draft
        do {
            let id = try owner.submitComment(draft, for: screen, document: document, changed: drafts.hasChanges(draft))
            panel.inboxMessage = nil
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
            if thread.resolved { display(.thread(id)) }
            else { back() }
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
        panes.update(threads, panel: panel, active: activeTab, screen: screen)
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
