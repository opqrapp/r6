import AppKit

/// The query belongs to the window. Switching workspaces changes the source, never the search.
final class FindPanel: NSView {
    struct SavedSearch {
        var query = ""
        var options = FindOptions()
        var selection: FindHit.ID?
        var limit = 30
        var scroll = NSPoint.zero

        var hasQuery: Bool {
            FindMatcher.searchTerm(query, options: options) != nil
        }

        func hasSameQuery(as other: Self) -> Bool {
            guard options == other.options else { return false }
            // ICU patterns distinguish composed and decomposed text. Literal search normalizes both.
            return options.regex ? query.utf8.elementsEqual(other.query.utf8) : query == other.query
        }
    }

    weak var panel: NavigationSidebar?
    let header = FindHeader()
    var search: QuickMoveField { header.search }
    let list = FindList()
    var linkEditor: InlineNameEditor? {
        didSet {
            oldValue?.removeFromSuperview()
            if let linkEditor { addSubview(linkEditor) }
            needsLayout = true
        }
    }
    private let scroll = AppScrollView()
    private let message = NSTextField(wrappingLabelWithString: "")
    private var state = SavedSearch()
    private(set) var pins: [SavedSearch] = []
    var pinIndex: Int? { pins.firstIndex { $0.hasSameQuery(as: state) } }
    private var source: [FindItem] = []
    private var preferred: FindDocumentID?
    private var progress: String?
    private var error: String?
    private var selectionError: String?
    private var more = false
    private var followFirstResult = false
    private var restoring = false
    private var pendingEnter = false
    private var pendingStep = false
    private(set) var searchTask: Task<Void, Never>?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        search.find = self
        header.find = self
        list.find = self
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                              name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        message.font = .r6Font(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 3
        addSubview(header)
        addSubview(scroll)
        addSubview(message)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width
        header.frame = NSRect(x: 0, y: 0, width: width, height: 66)
        let inset = max(0, width - 24)
        let size = message.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inset, height: 50))
        let height = message.isHidden ? 0 : min(50, ceil(size?.height ?? 16)) + 4
        if let linkEditor {
            linkEditor.frame = NSRect(x: 12, y: header.frame.maxY, width: inset, height: linkEditor.height(for: inset))
        }
        let top = linkEditor.map { $0.frame.maxY + 6 } ?? header.frame.maxY
        message.frame = NSRect(x: 12, y: top, width: inset, height: height)
        let available = max(0, bounds.height - message.frame.maxY)
        let row = list.selectedRow
        let keepVisible = row >= 0 && available < scroll.frame.height &&
            scroll.documentVisibleRect.intersects(list.rect(ofRow: row))
        scroll.frame = NSRect(x: 0, y: message.frame.maxY, width: width, height: available)
        list.sizeLastColumnToFit()
        if keepVisible { list.scrollRowToVisible(row) }
    }

    private var currentDocument: FindDocumentID? {
        guard let owner = panel?.controller, let id = owner.currentID else { return nil }
        return FindDocumentID(workspaceID: owner.remoteID ?? owner.store.id, documentID: id)
    }

    func start() {
        // The visible panel owns the ranking, even if a new query follows a tab preview.
        preferred = currentDocument
        beginFinding()
    }

    private func beginFinding() {
        guard state.hasQuery else {
            render()
            return
        }
        panel?.controller?.startFinding { [weak self] items, status in
            guard let self, panel?.isSearching == true else { return }
            source = items
            progress = status
            if items.isEmpty {
                // A revoked workspace must disappear immediately, even with a search in flight.
                if list.selected != nil { clearSelection() }
                list.show([], keeping: nil)
                panel?.controller?.previewFindHit(nil)
            }
            run()
        }
    }

    func stop() {
        remember()
        cancelWork()
        progress = nil
        source = []
        list.show([], keeping: nil)
        panel?.controller?.stopFinding()
    }

    func reset() {
        state = SavedSearch()
        search.stringValue = ""
        header.options = state.options
    }

    func queryChanged() {
        guard panel?.isSearching == true else { return }
        pendingEnter = false
        pendingStep = false
        guard !search.input.hasMarkedText() else { return }
        let next = SavedSearch(query: search.stringValue, options: header.options)
        guard !next.hasSameQuery(as: state) else { return }
        guard next.hasQuery else {
            stop()
            state = next
            render()
            return
        }
        remember()
        replace(with: next, restoring: false)
    }

    private func replace(with searchState: SavedSearch, restoring: Bool) {
        cancelWork()
        panel?.controller?.finding.opening = nil
        panel?.controller?.previewFindHit(nil)
        state = searchState
        list.show([], keeping: nil)
        followFirstResult = true
        self.restoring = restoring
        if panel?.controller?.finding.active == true {
            run()
        } else {
            beginFinding()
        }
    }

    private func cancelWork() {
        searchTask?.cancel()
        searchTask = nil
        pendingEnter = false
        pendingStep = false
        followFirstResult = false
        restoring = false
        more = false
        error = nil
        selectionError = nil
    }

    private func run() {
        searchTask?.cancel()
        error = nil
        searchTask = Task { [weak self, source, state, preferred] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                FindMatcher.search(source, query: state.query, options: state.options,
                                   limit: state.limit, preferred: preferred)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            apply(result)
        }
        render()
    }

    private func apply(_ result: FindResults) {
        let previous = list.selected
        let wasVisible = previous != nil && list.visibleRect.intersects(list.rect(ofRow: list.selectedRow))
        let origin = list.items.isEmpty ? state.scroll : scroll.documentVisibleRect.origin
        more = result.more
        error = result.error
        let ready = !search.input.hasMarkedText() && error == nil
        let initial = followFirstResult && !result.hits.isEmpty
        if initial {
            // Late arrivals may change order, but cannot select a row after the user saw none.
            followFirstResult = false
            if ready, !pendingStep, state.selection == nil, let first = result.hits.first,
               first.item.id.document == preferred, preferred == currentDocument {
                state.selection = first.id
            }
        }
        list.show(result.hits, keeping: state.selection)
        if let previous, previous.id == state.selection,
           list.selected?.ranges != previous.ranges ||
           list.selected?.item.text.utf8.elementsEqual(previous.item.text.utf8) != true {
            panel?.controller?.previewFindHit(nil)
            clearSelection()
        } else if state.selection != nil, list.selected == nil, panel?.controller?.finding.isLoading != true {
            clearSelection()
        }
        searchTask = nil
        render()
        layoutSubtreeIfNeeded()
        list.scroll(origin)
        if (wasVisible || restoring), list.selected != nil { list.scrollRowToVisible(list.selectedRow) }
        guard ready else {
            pendingEnter = false
            pendingStep = false
            return
        }
        if pendingStep, !list.items.isEmpty {
            pendingStep = false
            step(1)
        } else if pendingEnter, !list.items.isEmpty {
            activate()
        } else if let selected = list.selected {
            // A saved search restores the selected comment without opening its sidebar.
            if restoring, case .comment = selected.item.id.target {
                followSelection()
            } else if restoring {
                activate()
            } else if initial, search.currentEditor() != nil {
                followSelection()
            } else if previous != nil {
                panel?.controller?.refreshFindPreview(selected)
            }
        }
        if list.selected != nil || panel?.controller?.finding.isLoading != true {
            pendingEnter = false
            if list.items.isEmpty { pendingStep = false }
            restoring = false
            followFirstResult = false
        }
        scrolled()
    }

    private func render() {
        let hasQuery = state.hasQuery
        let searching = searchTask != nil && list.items.isEmpty
        let empty = hasQuery && list.items.isEmpty ? "검색 결과가 없습니다." : ""
        let hint = list.items.isEmpty || list.selected != nil || state.selection != nil ? empty :
            "↓ 첫 결과 보기 · ↵ 첫 결과 열기"
        let status = error ?? selectionError ?? progress ?? (searching ? "검색 중…" : hint)
        message.stringValue = status
        message.toolTip = status
        message.isHidden = status.isEmpty
        message.textColor = error == nil && selectionError == nil ? .secondaryLabelColor : .systemRed
        header.render(hasQuery: hasQuery, position: list.selectedRow + 1, total: list.items.count, more: more,
                      canPin: hasQuery && error == nil && !searching,
                      pinned: pinIndex != nil, hasPins: !pins.isEmpty)
        needsLayout = true
    }

    @objc private func scrolled() {
        guard more, searchTask == nil, !list.items.isEmpty, panel?.isSearching == true else { return }
        let last = list.rect(ofRow: list.items.count - 1)
        if scroll.documentVisibleRect.maxY + 80 >= last.maxY { nextPage() }
    }

    private func nextPage() {
        guard searchTask == nil, more, state.limit <= Int.max - 30 else { return }
        state.limit += 30
        run()
    }

    func step(_ delta: Int) {
        guard !search.input.hasMarkedText(), delta == 1 || delta == -1 else { return }
        if search.currentEditor() == nil { window?.makeFirstResponder(search) }
        pendingEnter = false
        if list.items.isEmpty {
            pendingStep = delta == 1 && (searchTask != nil || panel?.controller?.finding.isLoading == true)
            return
        }
        if list.selectedRow == -1, delta == -1 { return }
        let target = max(0, list.selectedRow + delta)
        pendingStep = target == list.items.count && more
        if pendingStep { nextPage() }
        else { list.select(min(target, list.items.count - 1)) }
    }

    func followSelection() {
        guard !search.input.hasMarkedText(), let hit = list.selected else { return }
        panel?.controller?.finding.opening = nil
        rememberSelection(hit)
        panel?.controller?.previewFindHit(hit)
    }

    func activate() {
        guard !search.input.hasMarkedText(), error == nil, panel?.isSearching == true else { return }
        if list.selected == nil {
            guard state.selection == nil, selectionError == nil else { return }
            list.select(0, preview: false)
        }
        guard let hit = list.selected else {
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
        restoring = false
        followFirstResult = false
        render()
    }

    private func remember() {
        state.scroll = scroll.documentVisibleRect.origin
        if let index = pinIndex { pins[index] = state }
    }

    func togglePin() {
        if let index = pinIndex {
            pins.remove(at: index)
        } else if state.hasQuery && error == nil {
            remember()
            pins.append(state)
        }
        render()
    }

    func restorePin(at index: Int) {
        guard pins.indices.contains(index) else { return }
        remember()
        let saved = pins[index]
        search.stringValue = saved.query
        header.options = saved.options
        replace(with: saved, restoring: saved.selection != nil)
        window?.makeFirstResponder(search)
    }
}
