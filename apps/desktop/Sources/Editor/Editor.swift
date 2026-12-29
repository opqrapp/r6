import AppKit

@MainActor
class OutlineEditor: NSTextView {
    // Update the outline, line offsets and workspace IDs together here.
    private(set) var outline = try! Outline() {
        willSet {
            pendingReplacement = nil
            clearImageControls()
        }
        didSet { cancelImagePaste("본문이 바뀌어 이미지 붙여넣기를 취소했습니다.") }
    }
    private(set) var workspace: WorkspaceContent?
    var trackSharedEdits = false
    private(set) var sharedUndo = SharedUndo()
    weak var documentSession: DocumentSession?
    var onPaneActivate: (() -> Void)?
    var tracksReplacement: Bool { trackSharedEdits || documentSession?.hasMultipleViews == true }
    var workspaceID: String?
    private var peerOverlay: PeerOverlay?
    weak var presence: WorkspacePresence? {
        didSet { invalidatePeerOverlays() }
    }
    var onWorkspaceChange: ((WorkspaceChange) -> Void)?
    var onFocusChange: (() -> Void)?
    var onCompletionVisibilityChange: (() -> Void)?
    private var presentedFocusID: UInt64?
    var onCreatePage: ((NSRange) -> Void)? {
        didSet { if onCreatePage == nil { pageCommand = nil } }
    }
    var pageCommand: PageCommandButton? {
        didSet { oldValue?.removeFromSuperview() }
    }
    var onOpenPart: ((WorkspacePart) -> Void)?
    var onOpenComment: ((CommentHit) -> Void)?
    weak var selectionTools: SelectionFormatController?
    var resolveAsset: ((String) -> URL?)?
    var workspaceRowID: String? { workspace?.ids[outline.rows[lines[selectedLines.lowerBound].row].id] }

    private(set) var lines = VisibleLines([
        Line(row: 0, start: 0, controls: .init(parent: false, collapsed: false, focused: false, style: .normal, number: 0))
    ])
    var paragraphFonts = AppSettings.paragraphFonts
    var styledWidth: CGFloat = 0
    var keepCaretOnLiveResize = false
    private(set) var deepestLevel = 0
    var visibility = BranchVisibility()
    var findMatches: FindMatches? {
        didSet { if oldValue != nil || findMatches != nil { needsDisplay = true } }
    }
    var findRanges: [NSRange] = [] {
        didSet { if !oldValue.isEmpty || !findRanges.isEmpty { needsDisplay = true } }
    }
    var onFindInteraction: (() -> Void)?

    // Until row navigation begins, Escape preserves the exact text selection.
    var selectingUp: Bool?
    var selectionHistory: [NSRange] = []
    var isOutlineMode = false {
        didSet {
            guard isOutlineMode != oldValue else { return }
            cancelImagePaste("선택이 바뀌어 이미지 붙여넣기를 취소했습니다.")
            selectionTools?.schedule()
            pageCommand = nil
            selectingUp = nil
            typingEnd = nil
            pendingReplacement = nil
            selectionHistory.removeAll()
            insertionPointColor = isOutlineMode ? .clear : .systemOrange
            selectedTextAttributes[.backgroundColor] = isOutlineMode ? NSColor.clear : NSColor.selectedTextBackgroundColor
            updateInsertionPointStateAndRestartTimer(true)
            needsDisplay = true
        }
    }

    var composition = Composition()
    var pendingReplacement: (original: Row, end: Int, range: NSRange)?
    var imagePasteTask: Task<Void, Never>?
    var imageResize: ImageResize?
    var imageControls: ImageControls? {
        didSet { oldValue?.removeFromSuperview() }
    }
    var pendingCut: CutRestoration?
    let highlighting = CodeHighlighting()
    let commentHighlights = CommentHighlights()
    private var typingEnd: (row: Int, offset: Int, time: TimeInterval)?
    private(set) var restoringTree = false
    private(set) var rowMotion: RowMotion?
    var consumedFocusPress = false
    private(set) lazy var hoverArea = NSTrackingArea(rect: .zero, options: [
        .inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate
    ], owner: self, userInfo: nil)
    private(set) var hoveredRow: RowLayout?

    func setHoveredRow(_ row: RowLayout?) {
        let oldValue = hoveredRow
        hoveredRow = row
        guard row?.handle != oldValue?.handle || row?.controls != oldValue?.controls else { return }
        if let rect = oldValue?.gripRect { setNeedsDisplay(rect) }
        if let rect = row?.gripRect { setNeedsDisplay(rect) }
    }

    var rowDrag: RowDrag? {
        didSet { oldValue?.stop() }
    }
    var allowsMotion = true
    var placingCaretByClick = false
    var motionEnabled: Bool {
        allowsMotion && AppSettings.editorMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    var protectedKey: UInt16?

    override convenience init(frame: NSRect) {
        self.init(usingTextLayoutManager: true)
        if let manager = textLayoutManager {
            manager.delegate = self
            manager.textSelectionNavigation = OutlineSelectionNavigation(manager)
        }
        self.frame = frame
        isRichText = false
        importsGraphics = false
        allowsUndo = false
        isHorizontallyResizable = false
        isVerticallyResizable = true
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: frame.height)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainer?.widthTracksTextView = true
        textContainerInset = NSSize(width: Self.horizontalInset, height: 36)
        textContainer?.lineFragmentPadding = 31
        font = rowFont
        insertionPointColor = .systemOrange
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        setAccessibilityLabel("개요 편집기")
        addTrackingArea(hoverArea)
        setAccessibilityHelp("왼쪽 점을 클릭하거나 Option Command 오른쪽 화살표로 해당 행에 집중합니다. Option Command 왼쪽 화살표로 집중하기 전 위치로 돌아갑니다. 바로 위 부모로 이동하려면 개요 메뉴에서 한 단계 위로를 선택합니다. 점을 끌거나 Control Command 위아래 화살표로 가지를 옮깁니다. Escape로 행을 선택하고 Shift 위아래 화살표로 선택을 늘립니다. Command 9로 접고 Command 0으로 펼칩니다.")
        useTypingStyle(of: lines[0])
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFonts),
                                               name: AppSettings.editorFontChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(imageSelectionChanged),
                                               name: NSTextView.didChangeSelectionNotification, object: self)
    }

    override func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {
        // Let TextKit place the real caret and IME anchor immediately. Animate only its visual offset.
        let indicator = subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }
        let old = indicator?.layer?.position
        super.updateInsertionPointStateAndRestartTimer(restart)
        if let indicator, !indicator.isHidden, selectedRange().length == 0 {
            let caret = webLinkCaret(indicator.frame, at: selectedRange().location)
            if caret != indicator.frame { indicator.setFrameOrigin(caret.origin) }
        }
        if rowMotion != nil, old != indicator?.layer?.position || indicator?.isHidden != false || selectedRange().length > 0 {
            stopMotion()
        }
        guard let indicator, indicator.superview === self, let layer = indicator.layer, let old else { return }
        animateCaret(indicator, layer: layer, from: old)
    }

    func loadWorkspace(_ rows: [WorkspaceRow]) throws {
        let content = WorkspaceContent()
        try install(content.load(rows), workspace: content)
    }

    func openPane(from source: OutlineEditor) {
        assert(source.canFollow && source.workspace != nil && source.documentSession === documentSession)
        workspaceID = source.workspaceID
        workspace = source.workspace
        resolveAsset = source.resolveAsset
        trackSharedEdits = source.trackSharedEdits
        sharedUndo = source.sharedUndo
        isEditable = source.isEditable
        visibility = source.visibility
        presentedFocusID = source.presentedFocusID
        let range = source.selectedRange()
        let endpoint = source.selectingUp == true ? range.location : NSMaxRange(range)
        let line = source.lines[source.line(at: endpoint)]
        let row = source.outline.rows[line.row]
        let caret = Selection(row.id, row.collaborationColumn(endpoint - line.start))
        // The split starts with the same visible rows. Reuse their offsets and
        // attributed text, but give each TextKit stack its own editable storage.
        guard let body = source.textStorage, let storage = textStorage else {
            present(source.outline, at: caret, scrollToCaret: false)
            return
        }
        outline = source.outline
        lines = source.lines
        deepestLevel = source.deepestLevel
        styledWidth = source.styledWidth
        restoringTree = true
        defer { restoringTree = false }
        if let last = lines.last { useTypingStyle(of: last) }
        storage.setAttributedString(body)
        restore(caret)
        highlighting.refresh(in: self)
        finishLayout(scrollToCaret: false)
        scroll(source.visibleRect.origin)
    }

    func reflectHiddenText(_ tree: Outline, row: Int) {
        assert(tree.rows.count == outline.rows.count && tree.rows[row].id == outline.rows[row].id)
        assert(lines.index(ofRow: row) == nil)
        // For projected lines a hidden row contributes no characters to TextKit.
        pendingCut = nil
        endTypingGroup()
        outline = tree
    }

    func load(_ data: Data) throws {
        try install(Outline(data: data), workspace: nil)
    }

    private func install(_ new: Outline, workspace: WorkspaceContent?) {
        finishComposition()
        self.workspace = workspace
        editingUndoManager?.removeAllActions()
        visibility = BranchVisibility()
        present(new, at: Selection(new.rows[0].id, 0))
    }

    var editingPasteboard: NSPasteboard { .general }

    func drawControls(for rows: [RowLayout], at point: CGPoint) {
        guard let first = rows.first, let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: point.x - first.origin.x, y: point.y - first.origin.y)
        for row in rows { row.drawControls(showLinks: composition.pending?.line.row != lines[row.index].row) }
    }

    func stopMotion() {
        rowMotion?.stop()
        rowMotion = nil
    }

    func invalidatePeerOverlays() {
        guard !restoringTree, composition.depth == 0 else { return }
        if presence?.peers.isEmpty == false {
            if peerOverlay == nil { peerOverlay = PeerOverlay() }
            peerOverlay?.refresh(in: self)
        } else {
            guard let peerOverlay else { return }
            peerOverlay.removeFromSuperview()
            self.peerOverlay = nil
        }
        setNeedsDisplay(visibleRect)
    }

    func present(_ new: Outline, at selection: Selection, motion: RowMotion.Change? = nil,
                 scrollToCaret: Bool = true, reuse: ParagraphReuse = .none,
                 refreshing content: WorkspaceContent? = nil) {
        pageCommand = nil
        rowDrag = nil
        pendingCut = nil
        let transition = motion.flatMap { RowMotion(editor: self, change: $0, previous: rowMotion) }
        stopMotion()
        typingEnd = nil
        let previous = outline
        let oldLines = lines
        let previousFocus = presentedFocusID
        let previousEmpty = completionScopeIsEmpty, previousInherited = focusHasCompletedAncestor
        let branches = content == nil ? nil : branchState
        outline = new
        var caret = selection
        if let content, let branches, let row = new.rows.index(ofID: selection.first) {
            content.pageTitles = workspace?.pageTitles ?? [:]
            workspace = content
            caret = restoreVisibility(branches, at: row, selection: selection)
        }
        let range = scope(containing: caret)
        (lines, deepestLevel) = projectLines(in: range, selection: caret)
        caret = fitCompletionSelection(caret)
        presentedFocusID = focusID
        let base = new.rows[lines[0].row].depth
        let update = paragraphs(reusing: reuse, previous: previous, oldLines: oldLines, base: base)
        // AppKit briefly puts the insertion point at the end while replacing the document.
        styledWidth = bounds.width
        restoringTree = true
        defer {
            restoringTree = false
            selectionTools?.schedule()
            invalidatePeerOverlays()
            if previousEmpty != completionScopeIsEmpty || previousInherited != focusHasCompletedAncestor {
                onCompletionVisibilityChange?()
            }
            if previousFocus != focusID { onFocusChange?() }
        }
        // TextKit lays out the final empty paragraph using typing attributes.
        if let last = lines.last { useTypingStyle(of: last) }
        if let storage = textStorage {
            let start = lines[update.first].start
            let limit = update.oldEnd < oldLines.count ? oldLines[update.oldEnd].start : storage.length
            storage.replaceCharacters(in: NSRange(location: start, length: limit - start), with: update.body)
        }
        restore(caret)
        highlighting.refresh(in: self)
        commentHighlights.refresh(in: self)
        finishLayout(scrollToCaret: scrollToCaret && motion?.dropID == nil)
        if case let .focus(id, _, offset?) = motion, id == caret.first { restoreZoomOffset(offset) }
        if let transition {
            let started = transition.play(in: self, selection: caret.first) { [weak self, weak transition] in
                guard let self, let transition, self.rowMotion === transition else { return }
                self.stopMotion()
            }
            if started { rowMotion = transition }
        }
    }

    func replaceTree(_ tree: Outline, at caret: Selection, name: String, original: Selection? = nil,
                     motion: RowMotion.Change? = nil, scrollToCaret: Bool = true, restoringIDs: WorkspaceIDs? = nil,
                     expanding: Set<UInt64> = [], collapsing: Set<UInt64> = [], contentRow: Int? = nil,
                     replayingIDs: Bool = false) {
        guard isEditable else { return }
        let previous = outline
        let before = original ?? selection()
        let history = trackSharedEdits ? SharedUndo.Frame(self) : nil
        let ids = workspace?.ids
        let change: WorkspaceChange
        let pairedIDs = restoringIDs == nil || replayingIDs
        if let contentRow {
            assert(tree.rows.count == previous.rows.count)
            assert(tree.rows[contentRow].id == previous.rows[contentRow].id)
            assert(tree.rows[contentRow].depth == previous.rows[contentRow].depth)
            change = contentChange(at: contentRow, from: previous, to: tree, before: before, after: caret)
        } else if let restoringIDs, !pairedIDs {
            // A cut can restore UUIDs from a third tree. Its undo and redo must also use a full save.
            workspace?.ids = restoringIDs
            change = .all
        } else {
            change = workspace?.updateIDs(from: previous, to: tree, restoring: restoringIDs) ?? .all
        }
        let folded = visibility.folded
        visibility.expand(expanding)
        visibility.restoreFolds(collapsing)
        // A pre-composition selection means AppKit has already changed the backing storage.
        present(tree, at: caret, motion: motion, scrollToCaret: scrollToCaret,
                reuse: original == nil ? .matching : .none)
        visibility.removeMissingFolds(in: tree.rows)
        // Replay only folds changed by the edit. The user can toggle unrelated branches later.
        let opened = folded.subtracting(visibility.folded)
        let closed = visibility.folded.subtracting(folded)
        let ticket = history.flatMap { sharedUndo.save($0, at: before, in: self, row: contentRow, replacing: change.replacedRange) }
        record(name) { editor in
            if let ticket, ticket.performIfNeeded(in: editor, named: name) { return }
            editor.replaceTree(previous, at: before, name: name, motion: motion,
                               scrollToCaret: scrollToCaret, restoringIDs: ids, expanding: closed, collapsing: opened,
                               contentRow: contentRow, replayingIDs: pairedIDs)
        }
        onWorkspaceChange?(change)
    }

    func endTypingGroup() {
        typingEnd = nil
    }

    func changeText(_ text: String, at row: Int, before: Selection, typing: Bool = false,
                    restore caret: Selection? = nil, replacing range: NSRange? = nil,
                    restoringRuns: [InlineRun]? = nil) {
        guard isEditable else { return }
        let prior = outline.rows[row]
        let old = prior.text
        guard !old.utf8.elementsEqual(text.utf8) else {
            // A cancelled composition can restore the characters without their attributes.
            if prior.needsInlineStyle { refreshInlineStyle(at: row) }
            return
        }
        let history = trackSharedEdits ? SharedUndo.Frame(self) : nil
        do {
            // Keep the old rope root intact until sibling views have mapped their selections.
            let next = try documentSession?.hasMultipleViews == true ? outline.copying() : outline
            try next.setText(text, at: row, replacing: range)
            if let restoringRuns { try next.setRuns(restoringRuns, at: row) }
            outline = next
            pendingCut = nil
            let delta = text.utf16.count - old.utf16.count
            let now = ProcessInfo.processInfo.systemUptime
            let continues = typing && typingEnd?.row == row && typingEnd?.offset == before.start
                && now - (typingEnd?.time ?? 0) < 1
            if !continues {
                let ticket = history.flatMap { sharedUndo.save($0, at: before, in: self, row: row, replacing: range) }
                recordInput(prior, at: row, selection: before, replacing: range, ticket: ticket)
            }
            typingEnd = typing ? (row, before.start + delta, now) : nil
            if let caret {
                present(outline, at: caret, reuse: .except(row: row))
            } else {
                lines.textChanged(in: outline.rows, at: row, by: delta)
                if prior.needsInlineStyle || outline.rows[row].needsInlineStyle { refreshInlineStyle(at: row) }
            }
            let hint = range.flatMap {
                CRDTEditHint(replacing: $0, before: old.utf16.count, after: text.utf16.count)
            }
            onWorkspaceChange?(.content(row, hint: hint))
        } catch {
            present(outline, at: before)
            presentError(error)
        }
    }
}
