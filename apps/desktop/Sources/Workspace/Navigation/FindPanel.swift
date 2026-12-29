import AppKit

/// Search follows each active occurrence without taking focus from the query.
final class FindPanel: NSView {
    weak var panel: NavigationSidebar?
    let header = FindHeader()
    let body = FindPanelBody()
    let footer = FindFooter()
    var search: QuickMoveField { header.search }
    var list: FindList { body.list }
    var linkEditor: InlineNameEditor? {
        didSet {
            oldValue?.removeFromSuperview()
            if let linkEditor { addSubview(linkEditor) }
            needsLayout = true
        }
    }
    private var state = FindSearch()
    private var history = FindHistory()
    var pins: [FindSearch] { history.pins }
    var recent: [FindSearch] { history.recent }
    var pinIndex: Int? { history.pinIndex(state) }
    private var source: [FindItem] = [] {
        didSet { scopedItems = nil }
    }
    private var scopedItems: [FindItem]?
    private var preferred: FindDocumentID?
    private var displayed: FindDocumentID?
    private var progress: String?
    private var error: String?
    private var selectionError: String?
    private var more = false
    private var pendingEnter = false
    private var pendingStep = false
    private(set) var searchTask: Task<Void, Never>?
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        search.find = self
        header.find = self
        footer.find = self
        body.find = self
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification, object: body.scroll.contentView)
        for view in [header, body, footer] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width
        header.frame = NSRect(x: 0, y: 0, width: width, height: header.height)
        if let linkEditor {
            var row = FindLayout.row(width: width, top: header.frame.maxY)
            row.size.height = linkEditor.height(for: row.width)
            linkEditor.frame = row
        }
        let top = linkEditor.map { $0.frame.maxY + FindLayout.gap } ?? header.frame.maxY
        let height = footer.isHidden ? 0 : footer.height
        footer.frame = NSRect(x: 0, y: max(top, bounds.height - height), width: width, height: height)
        body.frame = NSRect(x: 0, y: top, width: width, height: footer.frame.minY - top)
    }

    private var currentDocument: FindDocumentID? {
        // A temporary tab must not become the scope when the user narrows the search.
        guard let owner = panel?.controller else { return nil }
        let layout = owner.finding.tabs?.origin ?? owner.paneLayout
        guard let tab = layout.activeTab, let content = owner.panes.contents[tab.id] else { return nil }
        let space = content.space
        return FindDocumentID(workspaceID: space.remoteID ?? space.store.id, documentID: content.session.id)
    }

    var canSearchCurrentDocument: Bool { currentDocument != nil }

    func start() {
        preferred = currentDocument
        displayed = currentDocument
        state = state.inDocument(currentDocument)
        beginFinding()
    }

    func refreshScope() {
        guard displayed != currentDocument else { return }
        displayed = currentDocument
        guard state.hasQuery, state.currentOnly else { return }
        remember()
        replace(with: state.inDocument(currentDocument))
    }

    private func beginFinding() {
        guard state.hasQuery else {
            body.show(history: history)
            render()
            return
        }
        body.showResults()
        panel?.controller?.startFinding { [weak self] items, status in
            guard let self, panel?.isSearching == true else { return }
            source = items
            progress = status
            if items.isEmpty {
                // Remove revoked results immediately, even while another search is in flight.
                if list.selected != nil { clearSelection() }
                list.show([], keeping: nil)
                panel?.controller?.previewFindHit(nil)
            }
            run()
        }
    }

    func stop(record: Bool = true) {
        remember()
        if record, error == nil, !search.input.hasMarkedText() {
            // Escape can arrive before the worker has validated a newly typed pattern.
            if !state.options.regex || searchTask == nil ||
                FindMatcher.search([], query: state.query, options: state.options, limit: 0).error == nil {
                history.record(state)
            }
        }
        cancelWork()
        progress = nil
        source = []
        list.show([], keeping: nil)
        panel?.controller?.stopFinding()
    }

    func recordOpen() {
        displayed = currentDocument
        remember()
        history.record(state)
    }

    func reset() {
        state = FindSearch()
        showSettings(state)
    }

    func queryChanged() {
        guard panel?.isSearching == true else { return }
        pendingEnter = false
        pendingStep = false
        guard !search.input.hasMarkedText() else { return }
        let scope: FindSearch.Scope = header.currentOnly ? .current(currentDocument) : .all
        let next = FindSearch(query: search.stringValue, options: header.options, scope: scope,
                              targetType: header.targetType)
        guard !next.hasSameQuery(as: state) else {
            // An input method can finish without changing the query while a result arrives.
            if list.selected != nil, panel?.controller?.finding.preview == nil { preview() }
            return
        }
        remember()
        replace(with: next)
    }

    private func replace(with next: FindSearch) {
        if !next.hasQuery {
            stop(record: false)
            state = next
            body.show(history: history)
            render()
            return
        }
        cancelWork()
        panel?.controller?.previewFindHit(nil)
        if state.scope != next.scope || state.targetType != next.targetType { scopedItems = nil }
        state = next
        // Keep the existing order after opening a hit. Only a new search starts in that document.
        preferred = currentDocument
        body.showResults()
        list.show([], keeping: nil)
        if panel?.controller?.finding.active == true { run() }
        else { beginFinding() }
    }

    private func cancelWork() {
        searchTask?.cancel()
        searchTask = nil
        pendingEnter = false
        pendingStep = false
        more = false
        error = nil
        selectionError = nil
    }

    private func run() {
        searchTask?.cancel()
        error = nil
        searchTask = Task { [weak self, source, scopedItems, state, preferred] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                let items = scopedItems ?? state.items(in: source)
                let result = FindMatcher.search(items, query: state.query, options: state.options,
                                                limit: state.limit, preferred: preferred, documentOrder: true)
                return (items, result)
            }
            let (items, result) = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.scopedItems = items
            apply(result)
        }
        render()
    }

    private func apply(_ result: FindResults) {
        let previous = list.selected
        let origin = list.items.isEmpty ? state.scroll : body.scroll.documentVisibleRect.origin
        more = result.more
        error = result.error
        if state.selection == nil, selectionError == nil, !pendingStep {
            state.selection = result.hits.first?.id
        }
        list.show(result.hits, keeping: state.selection)
        if let previous, previous.id == state.selection, !previous.isSameOccurrence(as: list.selected) {
            clearSelection()
        } else if state.selection != nil, list.selected == nil, panel?.controller?.finding.isLoading != true {
            clearSelection()
        }
        searchTask = nil
        render()
        layoutSubtreeIfNeeded()
        list.scroll(origin)
        if list.selected != nil { list.scrollRowToVisible(list.selectedRow) }
        guard !search.input.hasMarkedText(), error == nil else {
            pendingEnter = false
            pendingStep = false
            return
        }
        if pendingStep, !list.items.isEmpty {
            pendingStep = false
            step(1)
        } else if pendingEnter, list.selected != nil {
            activate()
        } else if list.selected == nil || previous == nil || panel?.controller?.finding.preview != nil ||
                    panel?.controller?.finding.invalidatedPreview != nil {
            // Refocusing the query after opening a result must not restart preview on the next refresh.
            preview()
        }
        if panel?.controller?.finding.isLoading != true {
            pendingEnter = false
            pendingStep = false
        }
        scrolled()
    }

    private func render() {
        let hasQuery = state.hasQuery
        let missing = state.scope == .current(nil)
        let empty = hasQuery && list.items.isEmpty
        let searching = searchTask != nil || panel?.controller?.finding.isLoading == true
        let finished = empty && (!searching || error != nil)
        let fallback = missing ? "검색할 문서를 열어 주세요." : "검색 결과가 없습니다."
        let status = error ?? selectionError ?? progress ?? (empty ? (searching ? "검색 중…" : fallback) : "")
        body.status(status, failed: error != nil || selectionError != nil,
                    action: finished ? state.recovery(error: error) : nil)
        header.render(canPin: hasQuery && !missing && error == nil && searchTask == nil, pinned: pinIndex != nil)
        footer.render(hasQuery: hasQuery, position: list.selectedRow + 1, total: list.items.count, more: more,
                      selected: list.selected, lost: selectionError != nil)
        needsLayout = true
    }

    @objc private func scrolled() {
        guard more, searchTask == nil, !list.items.isEmpty, panel?.isSearching == true else { return }
        if body.scroll.documentVisibleRect.maxY + 80 >= list.rect(ofRow: list.items.count - 1).maxY { nextPage() }
    }

    private func nextPage() {
        guard searchTask == nil, more, state.limit <= Int.max - FindSearch.pageSize else { return }
        state.limit += FindSearch.pageSize
        run()
    }

    func step(_ delta: Int) {
        guard !search.input.hasMarkedText(), delta == 1 || delta == -1 else { return }
        if search.currentEditor() == nil { window?.makeFirstResponder(search) }
        guard state.hasQuery else { body.history.step(delta); return }
        pendingEnter = false
        if list.items.isEmpty {
            pendingStep = delta == 1 && (searchTask != nil || panel?.controller?.finding.isLoading == true)
            return
        }
        let target = list.selectedRow + delta
        guard target >= 0 else { return }
        pendingStep = target == list.items.count && more
        if pendingStep { nextPage() }
        else if target < list.items.count { list.select(target) }
    }

    func followSelection() {
        guard !search.input.hasMarkedText(), let hit = list.selected else { return }
        panel?.controller?.finding.opening = nil
        rememberSelection(hit)
        preview()
    }

    func preview() {
        guard let owner = panel?.controller, owner.finding.opening == nil, !search.input.hasMarkedText() else { return }
        owner.previewFindHit(list.selected)
        if list.selected == nil, !list.items.isEmpty { owner.highlightFindResults(list.items) }
    }

    func activate() {
        guard !search.input.hasMarkedText(), error == nil, panel?.isSearching == true else { return }
        guard state.hasQuery else { body.history.activate(); return }
        guard let hit = list.selected else {
            guard selectionError == nil, state.selection == nil else { return }
            pendingStep = false
            pendingEnter = searchTask != nil || panel?.controller?.finding.isLoading == true
            return
        }
        rememberSelection(hit)
        panel?.controller?.openFindHit(hit)
    }

    func previewFailed(_ hit: FindHit, message: String) {
        guard list.selected?.id == hit.id else { return }
        clearSelection(message)
    }

    func removePrivateHits(in workspace: String, documents: Set<String>) {
        let retained = list.items.filter {
            !$0.item.isPrivateTab || $0.item.id.workspaceID != workspace || !documents.contains($0.item.id.documentID)
        }
        guard retained.count != list.items.count else { return }
        let selected = list.selected?.id
        list.show(retained, keeping: selected)
        if selected != nil, list.selected == nil { clearSelection() }
        else { render() }
    }

    private func clearSelection(_ message: String = "결과가 바뀌었습니다. 다시 선택하세요.") {
        panel?.controller?.finding.opening = nil
        list.deselectAll(nil)
        rememberSelection(nil, error: message)
    }

    private func rememberSelection(_ hit: FindHit?, error: String? = nil) {
        state.selection = hit?.id
        selectionError = error
        pendingStep = false
        pendingEnter = false
        render()
    }

    private func remember() {
        guard state.hasQuery else { return }
        state.scroll = body.scroll.documentVisibleRect.origin
        history.updatePosition(state)
    }

    func togglePin() {
        guard !search.input.hasMarkedText(), pinIndex != nil || (searchTask == nil && error == nil) else { return }
        remember()
        history.toggle(state)
        render()
    }

    func restorePin(at index: Int) {
        guard pins.indices.contains(index) else { return }
        restore(pins[index])
    }

    private func showSettings(_ searchState: FindSearch) {
        search.stringValue = searchState.query
        header.options = searchState.options
        header.currentOnly = searchState.currentOnly
        header.targetType = searchState.targetType
    }

    func restore(_ saved: FindSearch) {
        guard !search.input.hasMarkedText(), panel?.isSearching == true else { return }
        remember()
        let next = saved.inDocument(currentDocument)
        showSettings(next)
        replace(with: next)
        window?.makeFirstResponder(search)
    }

    #if !R6_RELEASE
    func loadExample(pins: [FindSearch], recent: [FindSearch], query: String) {
        precondition(!state.hasQuery && history.pins.isEmpty && history.recent.isEmpty)
        for entry in pins { history.toggle(entry) }
        for entry in recent.reversed() { history.record(entry) }
        restore(FindSearch(query: query))
        search.input.setSelectedRange(NSRange(location: query.utf16.count, length: 0))
    }
    #endif

    func recover(_ action: FindRecovery) {
        restore(state.recovering(action))
    }
}
