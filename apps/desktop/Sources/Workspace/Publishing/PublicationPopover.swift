import AppKit

/// The document and editor are fixed for the lifetime of an open popover.
final class PublicationPopover: NSPopover, NSPopoverDelegate {
    enum Page {
        case loading, retry, create, manage, settings, confirmSettings, stop, ended
        case review, changes, full
    }

    let target: PublicationTarget
    weak var anchor: PublicationButton?
    weak var editor: OutlineEditor?
    let card = PublicationCard()
    let options = PublicationOptions()
    private(set) var state: PublicationState?
    private(set) var review: PublicationReview?
    private(set) var page = Page.loading
    private(set) var message: String?
    private(set) var warning: String?
    var previewStart = 0
    var inspecting = false
    private var submitting = false
    private var task: Task<Void, Never>?
    private let scroll = AppScrollView()

    init(target: PublicationTarget, button: PublicationButton, editor: OutlineEditor) {
        self.target = target
        self.anchor = button
        self.editor = editor
        super.init()
        behavior = .transient
        animates = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = card
        let controller = NSViewController()
        controller.view = scroll
        contentViewController = controller
        card.setAccessibilityLabel("웹 게시")
        options.onChange = { [weak self] field in
            self?.warning = nil
            self?.render(focus: field)
        }
        options.onCancel = { [weak self] in self?.cancelOperation(nil) }
    }

    required init?(coder: NSCoder) { nil }

    func present(at button: PublicationButton) {
        delegate = self
        render()
        show(relativeTo: button.bounds, of: button, preferredEdge: button.isFlipped ? .maxY : .minY)
        if isShown { load() }
    }

    func resize(focus: NSView?) {
        let size = card.finish()
        let height = (anchor?.window?.screen?.visibleFrame.height ?? 800) - 120
        contentSize = NSSize(width: size.width, height: min(size.height, max(220, min(590, height))))
        scroll.contentView.scroll(to: .zero)
        if let focus {
            card.window?.makeFirstResponder(focus)
            focus.scrollToVisible(focus.bounds)
        }
    }

    private var composing: Bool { (card.window?.firstResponder as? NSTextView)?.hasMarkedText() == true }
    private var available: Bool {
        isShown && anchor?.activeOwner(for: target.key) != nil && !submitting && !inspecting && !composing
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { !submitting && !inspecting && !composing }

    func popoverDidClose(_ notification: Notification) {
        guard delegate === self else { return }
        saveDraft()
        dismiss()
    }

    private func saveDraft() {
        if let state, [.settings, .confirmSettings, .create, .review].contains(page) {
            anchor?.draft = options.draft(document: target.key, version: state.version)
        }
    }

    func dismiss() {
        delegate = nil
        task?.cancel()
        task = nil
        if isShown { close() }
        options.password.stringValue = ""
        anchor?.closed(self)
    }

    override func cancelOperation(_ sender: Any?) {
        guard !submitting, !inspecting, !composing else { return }
        switch page {
        case .stop: move(.manage, focus: #selector(stop))
        case .settings:
            saveDraft()
            options.password.stringValue = ""
            move(.manage, focus: #selector(settings))
        case .confirmSettings: move(.settings)
        case .changes: move(.manage, focus: #selector(changes))
        case .full: move(.changes)
        case .review: move(.create, focus: #selector(preview))
        default:
            saveDraft()
            dismiss()
            // The popover never edits the outline selection. Return focus
            // only on explicit cancellation, not after clicking another view.
            if let editor, let owner = anchor?.activeOwner(for: target.key), editor.window === owner.window {
                editor.window?.makeFirstResponder(editor)
            }
        }
    }

    func showError(_ text: String, focus: NSView? = nil) {
        warning = text
        render(focus: focus)
    }

    private func move(_ page: Page, focus: Selector? = nil) {
        self.page = page
        warning = nil
        message = nil
        previewStart = 0
        render(action: focus)
    }

    @objc func load() {
        guard available else { return }
        task?.cancel()
        saveDraft()
        move(.loading)
        state = nil
        review = nil
        task = Task { [weak self, target] in
            do {
                let summary = try await target.load()
                guard let self, !Task.isCancelled, available else { return }
                state = summary
                anchor?.received(summary, for: target.key)
                // Keep stop and settings available even if the draft can't sync.
                if summary.active { move(.manage, focus: #selector(copyLink)) }
                let result = try await target.load(preview: true)
                guard let current = result.current else { throw SyncFailure.invalid }
                let compared = try await PublicationReview.compare(current, to: result.posted)
                guard !Task.isCancelled, available, page == .loading || page == .manage else { return }
                state = result
                review = compared
                anchor?.received(result, for: target.key)
                if result.active { move(.manage, focus: #selector(copyLink)) }
                else if summary.active { move(.ended) }
                else { editOptions(result) }
            } catch {
                guard let self, !Task.isCancelled, available, page == .loading || page == .manage else { return }
                page = state?.active == true ? .manage : .retry
                showError(error.localizedDescription)
            }
        }
    }

    private func editOptions(_ state: PublicationState) {
        let draft = anchor?.draft.flatMap { $0.document == target.key && $0.version == state.version ? $0 : nil }
        options.configure(state, draft: draft)
        move(state.active ? .settings : .create)
    }

    @objc func settings() {
        guard let state, available else { return }
        editOptions(state)
    }

    @objc func changes() { move(.changes) }
    @objc func full() { move(.full) }
    @objc func stop() { move(.stop, focus: #selector(cancelOperation(_:))) }

    @objc func preview() {
        guard available, let state else { return }
        var request = PublicationRequest(action: state.active ? "settings" : "create", version: state.version)
        guard applyOptions(to: &request) else { return }
        move(state.active ? .confirmSettings : .review)
    }

    var hiddenCount: Int {
        guard let review, let editor else { return 0 }
        return max(0, review.current.rows.count - (editor.completionScopeIsEmpty ? 0 : editor.lines.count))
    }

    private func applyOptions(to request: inout PublicationRequest) -> Bool {
        do {
            try options.apply(to: &request)
            if request.action == "settings", request.password == nil,
               request.duration == nil, request.expiresAt == nil {
                throw WorkspaceIssue("암호나 게시 기간을 변경하세요.")
            }
            return true
        } catch {
            page = state?.active == true ? .settings : .create
            showError(error.localizedDescription, focus: options.correctionField)
            return false
        }
    }

    @objc func submit() {
        guard available, let state else { return }
        let action: String
        switch page {
        case .review: action = "create"
        case .changes, .full: action = "update"
        case .confirmSettings: action = "settings"
        case .stop: action = "stop"
        default: return
        }
        var request = PublicationRequest(action: action, version: state.version)
        if request.changesContent { request.source = review?.current.source }
        if action == "create" || action == "settings" {
            guard applyOptions(to: &request) else { return }
        }
        task?.cancel()
        submitting = true
        renderBusy(action == "stop" ? "게시를 중단하고 있습니다…" : "게시 요청을 처리하고 있습니다…")
        task = Task { [weak self, target] in
            do {
                let result = try await target.submit(request)
                guard let self, !Task.isCancelled else { return }
                submitting = false
                guard available else { dismiss(); return }
                anchor?.draft = nil
                options.password.stringValue = ""
                anchor?.received(result, for: target.key)
                self.state = result
                if request.changesContent, let current = review?.current {
                    review = PublicationReview(current: current, posted: current, changes: [], removedFiles: nil)
                } else if action == "stop" {
                    review = nil
                }
                move(result.active ? .manage : .ended, focus: #selector(copyLink))
            } catch {
                guard let self, !Task.isCancelled else { return }
                submitting = false
                guard available else { dismiss(); return }
                if error is PublicationFailure {
                    saveDraft()
                    page = .retry
                }
                if action == "stop", case PublicationFailure.uncertain = error {
                    showError("중단 여부를 확인하지 못했습니다. 아직 링크가 열릴 수 있으니 게시 상태를 다시 확인하세요.")
                } else {
                    showError(error.localizedDescription)
                }
            }
        }
    }

    @objc func copyLink() {
        guard available, let url = state?.url else { return }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(url.absoluteString, forType: .string) else {
            return showError("링크를 복사하지 못했습니다. 다시 시도하세요.")
        }
        message = "게시 링크를 복사했습니다."
        render(action: #selector(copyLink))
    }

    @objc func openLink() {
        guard available, let url = state?.url else { return }
        if !NSWorkspace.shared.open(url) { showError("브라우저에서 링크를 열지 못했습니다.") }
    }
}
