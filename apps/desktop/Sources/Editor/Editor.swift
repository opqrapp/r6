import AppKit

@MainActor
class OutlineEditor: NSTextView {
    struct Line {
        let row: Int
        fileprivate(set) var start: Int
        let controls: RowLayout.Controls
    }

    // Update the outline, line offsets and workspace IDs together here.
    private(set) var outline = try! Outline()
    private(set) var workspace: WorkspaceContent?
    var workspaceID: String?
    var onWorkspaceChange: (() -> Void)?
    var onFocusChange: (() -> Void)?
    var onOpenPart: ((WorkspacePart) -> Void)?
    var resolveAsset: ((String) -> URL?)?
    var workspaceRowID: String? { workspace?.ids[outline.rows[lines[selectedLines.lowerBound].row].id] }

    private(set) var lines = [
        Line(row: 0, start: 0, controls: .init(parent: false, collapsed: false, focused: false, style: .normal, number: 0))
    ]
    var styledWidth: CGFloat = 0
    var keepCaretOnLiveResize = false
    private(set) var deepestLevel = 0
    var visibility = BranchVisibility()

    // Until row navigation begins, Escape preserves the exact text selection.
    var selectingUp: Bool?
    var selectionHistory: [NSRange] = []
    var isOutlineMode = false {
        didSet {
            guard isOutlineMode != oldValue else { return }
            selectingUp = nil
            typingEnd = nil
            selectionHistory.removeAll()
            insertionPointColor = isOutlineMode ? .clear : .systemOrange
            selectedTextAttributes[.backgroundColor] = isOutlineMode ? NSColor.clear : NSColor.selectedTextBackgroundColor
            updateInsertionPointStateAndRestartTimer(true)
            needsDisplay = true
        }
    }

    var composition = Composition()
    var pendingCut: CutRestoration?
    let highlighting = CodeHighlighting()
    private var typingEnd: (row: Int, offset: Int, time: TimeInterval)?
    private(set) var restoringTree = false
    private var rowMotion: RowMotion?
    private(set) lazy var hoverArea = NSTrackingArea(rect: .zero, options: [
        .inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited
    ], owner: self, userInfo: nil)
    private(set) var hoveredRow: RowLayout?
    var codeCursorRects: [CGRect] = []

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
    var motionEnabled: Bool { allowsMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var protectedKey: UInt16?
    let rowFont = NSFont.systemFont(ofSize: 18)

    override convenience init(frame: NSRect) {
        self.init(usingTextLayoutManager: true)
        textLayoutManager?.delegate = self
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
        textContainerInset = NSSize(width: 20, height: 36)
        textContainer?.lineFragmentPadding = 31
        font = rowFont
        insertionPointColor = .systemOrange
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        setAccessibilityLabel("개요 편집기")
        addTrackingArea(hoverArea)
        setAccessibilityHelp("왼쪽 점을 클릭하거나 Option Command 오른쪽 화살표로 해당 행에 집중합니다. Option Command 왼쪽 화살표로 한 단계 돌아갑니다. 점을 끌거나 Control Command 위아래 화살표로 가지를 옮깁니다. Escape로 행을 선택하고 Shift 위아래 화살표로 선택을 늘립니다. Command 9로 접고 Command 0으로 펼칩니다.")
        useTypingStyle(of: lines[0])
    }

    override func viewDidMoveToWindow() {
        setHoveredRow(nil)
        rowDrag = nil
        stopMotion()
        super.viewDidMoveToWindow()
        guard let manager = window?.undoManager else { return }
        manager.groupsByEvent = false
        manager.levelsOfUndo = 100
    }

    override func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {
        // Let TextKit place the real caret and IME anchor immediately. Animate only its visual offset.
        let indicator = subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }
        let old = indicator?.layer?.position
        super.updateInsertionPointStateAndRestartTimer(restart)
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

    func workspaceRows() throws -> [WorkspaceRow] {
        guard let workspace else { throw CocoaError(.fileWriteUnknown) }
        typingEnd = nil
        return try workspace.rows(outline.rows)
    }

    func load(_ data: Data) throws {
        try install(Outline(data: data), workspace: nil)
    }

    private func install(_ new: Outline, workspace: WorkspaceContent?) {
        finishComposition()
        self.workspace = workspace
        window?.undoManager?.removeAllActions()
        visibility = BranchVisibility()
        present(new, at: Selection(new.rows[0].id, 0))
    }

    func fileData() throws -> Data {
        guard workspace == nil else { throw CocoaError(.fileWriteUnknown) }
        // An edit after a save must register a new change with NSDocument.
        typingEnd = nil
        return try outline.data()
    }

    func verifySaved(_ data: Data) throws {
        let copy = try Outline(data: data)
        guard outline.rows.elementsEqual(copy.rows, by: {
            $0.id == $1.id && $0.depth == $1.depth && $0.style == $1.style && $0.language == $1.language
                && $0.text.utf8.elementsEqual($1.text.utf8)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }

    var editingPasteboard: NSPasteboard { .general }

    func drawControls(for rows: [RowLayout], at point: CGPoint) {
        guard let first = rows.first, let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: point.x - first.origin.x, y: point.y - first.origin.y)
        for row in rows { row.drawControls() }
    }

    func stopMotion() {
        rowMotion?.stop()
        rowMotion = nil
    }

    func present(_ new: Outline, at caret: Selection, motion: RowMotion.Change? = nil, scrollToCaret: Bool = true) {
        rowDrag = nil
        pendingCut = nil
        let transition = motion.flatMap { RowMotion(editor: self, change: $0, previous: rowMotion) }
        stopMotion()
        typingEnd = nil
        let oldRows = outline.rows
        let oldLines = lines
        // Explicit navigation already changed the path. Undo can still change it in scope().
        let previousFocus = oldLines[0].controls.focused ? oldRows[oldLines[0].row].id : nil
        outline = new
        let range = scope(containing: caret)
        let base = new.rows[range.lowerBound].depth
        reveal(caret.first)
        if caret.last != caret.first { reveal(caret.last) }
        for part in caret.additional {
            reveal(part.first)
            if part.last != part.first { reveal(part.last) }
        }
        lines.removeAll(keepingCapacity: true)
        deepestLevel = 0
        var numbers = ListNumbers(rows: new.rows, startingAt: range.lowerBound)
        var hiddenBelow = Int.max
        var offset = 0
        for i in range where new.rows[i].depth <= hiddenBelow {
            let row = new.rows[i]
            deepestLevel = max(deepestLevel, row.depth - base)
            let parent = hasChildren(i)
            let controls = RowLayout.Controls(parent: parent, collapsed: parent && visibility.folded.contains(row.id),
                                              focused: row.id == focusID, style: row.style,
                                              number: numbers.next(row.style, depth: row.depth - base))
            hiddenBelow = controls.collapsed ? row.depth : Int.max
            lines.append(Line(row: i, start: offset, controls: controls))
            offset += row.text.utf16.count + 1
        }
        let update = paragraphs(reusing: motion != nil, oldRows: oldRows, oldLines: oldLines, base: base)
        // AppKit briefly puts the insertion point at the end while replacing the document.
        styledWidth = bounds.width
        restoringTree = true
        defer {
            restoringTree = false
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
        finishLayout(scrollToCaret: scrollToCaret && motion?.dropID == nil)
        if let transition {
            let started = transition.play(in: self, selection: caret.first) { [weak self, weak transition] in
                guard let self, let transition, self.rowMotion === transition else { return }
                self.stopMotion()
            }
            if started { rowMotion = transition }
        }
    }

    private func record(_ name: String, _ action: @escaping @MainActor (OutlineEditor) -> Void) {
        guard let manager = window?.undoManager else { return }
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self, handler: action)
        manager.setActionName(name)
        manager.endUndoGrouping()
    }

    @objc func undo(_ sender: Any?) {
        finishComposition()
        window?.undoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        finishComposition()
        window?.undoManager?.redo()
    }

    func replaceTree(_ tree: Outline, at caret: Selection, name: String, original: Selection? = nil,
                     motion: RowMotion.Change? = nil, scrollToCaret: Bool = true, restoringIDs: [UInt64: String]? = nil) {
        let previous = outline
        let before = original ?? selection()
        let ids = workspace?.ids
        if let restoringIDs { workspace?.ids = restoringIDs } else { workspace?.updateIDs(tree.rows) }
        present(tree, at: caret, motion: motion, scrollToCaret: scrollToCaret)
        let missing = visibility.takeMissingFolds(in: tree.rows)
        record(name) { editor in
            editor.visibility.restoreFolds(missing)
            editor.replaceTree(previous, at: before, name: name, motion: motion,
                               scrollToCaret: scrollToCaret, restoringIDs: ids)
        }
        onWorkspaceChange?()
    }

    func endTypingGroup() {
        typingEnd = nil
    }

    func changeText(_ text: String, at row: Int, before: Selection, typing: Bool = false,
                    restore caret: Selection? = nil) {
        let old = outline.rows[row].text
        guard !old.utf8.elementsEqual(text.utf8) else { return }
        do {
            try outline.setText(text, at: row)
            pendingCut = nil
            let delta = text.utf16.count - old.utf16.count
            let now = ProcessInfo.processInfo.systemUptime
            let continues = typing && typingEnd?.row == row && typingEnd?.offset == before.start
                && now - (typingEnd?.time ?? 0) < 1
            if !continues {
                record("입력") { editor in
                    editor.changeText(old, at: row, before: editor.selection(), restore: before)
                }
            }
            typingEnd = typing ? (row, before.start + delta, now) : nil
            if let caret {
                present(outline, at: caret)
            } else {
                if delta != 0 {
                    for i in lines.indices.reversed() {
                        if lines[i].row <= row { break }
                        lines[i].start += delta
                    }
                }
            }
            onWorkspaceChange?()
        } catch {
            present(outline, at: before)
            presentError(error)
        }
    }
}
