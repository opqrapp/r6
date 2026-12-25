import AppKit

@MainActor
class OutlineEditor: NSTextView {
    private struct Line {
        let row: Int
        var start: Int
        let controls: RowLayout.Controls
    }

    // Offsets are UTF-16 positions within stable rows, never offsets into Blood strings.
    private struct Selection {
        let first: UInt64
        let last: UInt64
        let start: Int
        let end: Int
        let outline: Bool
        let reversed: Bool?
        var additional: [Selection] = []

        init(_ id: UInt64, _ offset: Int, through last: UInt64? = nil, end: Int? = nil,
             outline: Bool = false, reversed: Bool? = nil) {
            first = id
            self.last = last ?? id
            start = offset
            self.end = end ?? offset
            self.outline = outline
            self.reversed = reversed
        }
    }

    private var outline = try! Outline()
    private var workspace: WorkspaceContent?
    var workspaceID: String?
    var onWorkspaceChange: (() -> Void)?
    var onOpenPart: ((WorkspacePart) -> Void)?
    var resolveAsset: ((String) -> URL?)?
    var workspaceRowID: String? { workspace?.ids[outline.rows[lines[selectedLines.lowerBound].row].id] }

    func loadWorkspace(_ rows: [WorkspaceRow]) throws {
        let content = WorkspaceContent()
        try install(content.load(rows), workspace: content)
    }

    func workspaceRows() throws -> [WorkspaceRow] {
        guard let workspace else { throw CocoaError(.fileWriteUnknown) }
        typingEnd = nil
        return try workspace.rows(outline.rows)
    }

    func insertPart(_ part: WorkspacePart) throws {
        guard let workspace, isEditable, part.type != .text else { throw CocoaError(.fileWriteUnknown) }
        finishComposition()
        let token = try workspace.encode([part])
        let old = outline
        if isOutlineMode {
            _ = pasteRows(token)
        } else {
            let range = selectedRange()
            if range.length == 1, let storage = textStorage, sourceText(storage, range) == token { return }
            replace(range, with: token)
        }
        guard old !== outline else { throw WorkspaceIssue("선택한 위치에 첨부를 삽입할 수 없습니다.") }
    }

    private var lines = [Line(row: 0, start: 0, controls: .init(parent: false, collapsed: false, focused: false))]
    private var styledWidth: CGFloat = 0
    private var keepCaretOnLiveResize = false
    private var deepestLevel = 0
    private var folded: Set<UInt64> = []
    // Until row navigation begins, Escape preserves the exact text selection.
    private var selectingUp: Bool?
    private var selectionHistory: [NSRange] = []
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
    private var focusPath: [(id: UInt64, wasFolded: Bool)] = []
    private var focusID: UInt64? { focusPath.last?.id }
    private var pending: (line: Line, lastRow: Int, suffix: Int, before: Selection, typing: Bool)?
    private var typingEnd: (row: Int, offset: Int, time: TimeInterval)?
    private var inputDepth = 0
    private var caseSelection: NSRange?
    private var restoringTree = false
    private var rowMotion: RowMotion?
    private lazy var hoverArea = NSTrackingArea(rect: .zero, options: [
        .inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited
    ], owner: self, userInfo: nil)
    private(set) var hoveredRow: RowLayout? {
        didSet {
            guard hoveredRow?.handle != oldValue?.handle || hoveredRow?.controls != oldValue?.controls else { return }
            if let rect = oldValue?.gripRect { setNeedsDisplay(rect) }
            if let rect = hoveredRow?.gripRect { setNeedsDisplay(rect) }
        }
    }
    private var rowDrag: RowDrag? {
        didSet { oldValue?.stop() }
    }
    var allowsMotion = true
    var motionEnabled: Bool { allowsMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var protectedKey: UInt16?
    private let rowFont = NSFont.systemFont(ofSize: 18)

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
        typingAttributes = attributes(for: 0)
    }

    override func viewDidMoveToWindow() {
        hoveredRow = nil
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
        let prefix = "r6.caret."
        let active = layer.animationKeys()?.filter { $0.hasPrefix(prefix) } ?? []
        let target = layer.position
        let offset = CGPoint(x: old.x - target.x, y: old.y - target.y)
        let event = NSApp.currentEvent
        let verticalKey = event?.type == .keyDown && (event?.specialKey == .upArrow || event?.specialKey == .downArrow)
        let click = event?.type == .leftMouseDown || event?.type == .leftMouseUp
        let acrossLines = abs(offset.y) > indicator.frame.height / 2
        let wrap = acrossLines && (inputDepth > 0 || (!click && !verticalKey && abs(offset.x) > 48))
        guard !restoringTree, !indicator.isHidden, window?.isKeyWindow == true, window?.firstResponder === self,
              selectedRanges.count == 1, selectedRange().length == 0, !hasMarkedText(),
              !wrap, event?.type != .leftMouseDragged, visibleRect.contains(old), visibleRect.contains(target),
              motionEnabled else {
            for key in active { layer.removeAnimation(forKey: key) }
            return
        }
        guard target != old else { return }

        // Overlapping offsets preserve velocity during key repeat without queuing moves.
        let slide = CABasicAnimation(keyPath: "position")
        slide.isAdditive = true
        slide.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        slide.fillMode = .backwards
        slide.fromValue = offset
        slide.toValue = CGPoint.zero
        if inputDepth > 0 {
            slide.duration = active.isEmpty ? 0.055 : 0.042
        } else {
            slide.duration = active.isEmpty ? min(0.125, 0.075 + hypot(offset.x, offset.y) / 5000) : 0.060
        }
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.24, 0.36, 1)
        layer.add(slide, forKey: prefix + String(slide.beginTime))
    }

    func load(_ data: Data) throws {
        try install(Outline(data: data), workspace: nil)
    }

    private func install(_ new: Outline, workspace: WorkspaceContent?) {
        finishComposition()
        self.workspace = workspace
        window?.undoManager?.removeAllActions()
        folded.removeAll()
        focusPath.removeAll()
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
            $0.id == $1.id && $0.depth == $1.depth && $0.text.utf8.elementsEqual($1.text.utf8)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }

    private func indent(for depth: Int, width: CGFloat? = nil) -> CGFloat {
        min(CGFloat(depth) * 24, max(0, (width ?? bounds.width) - 210))
    }

    private func paragraphStyle(for depth: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent(for: depth)
        style.headIndent = style.firstLineHeadIndent
        // Continue AppKit's 28pt tab stops past the twelfth. A deeper indent can
        // otherwise leave no stop for a pasted tab and collapse the text layout.
        style.defaultTabInterval = 28
        style.minimumLineHeight = 24
        style.paragraphSpacing = RowLayout.lineHeight - style.minimumLineHeight
        return style
    }

    private func attributes(for depth: Int) -> [NSAttributedString.Key: Any] {
        [.font: rowFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraphStyle(for: depth)]
    }

    private func useTypingStyle(of line: Line) {
        let depth = outline.rows[line.row].depth - outline.rows[lines[0].row].depth
        if (typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent != indent(for: depth) {
            typingAttributes = attributes(for: depth)
        }
    }

    // At a soft wrap one UTF-16 position can belong to either visual line.
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        var result = super.firstRect(forCharacterRange: range, actualRange: actualRange)
        guard range.length == 0, range == selectedRange(), range.location != NSNotFound, let window,
              let manager = textLayoutManager,
              let location = manager.location(manager.documentRange.location, offsetBy: range.location) else { return result }
        var options: NSTextLayoutManager.SegmentOptions = .rangeNotRequired
        if selectionAffinity == .upstream { options.insert(.upstreamAffinity) }
        manager.enumerateTextSegments(in: NSTextRange(location: location), type: .selection,
                                      options: options) { _, rect, _, _ in
            let local = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
            guard self.visibleRect.contains(NSPoint(x: local.midX, y: local.midY)) else { return false }
            result = window.convertToScreen(self.convert(local, to: nil))
            return false
        }
        return result
    }

    private func line(at location: Int) -> Int {
        var low = 0, high = lines.count
        while high - low > 1 {
            let mid = (low + high) / 2
            if lines[mid].start <= location { low = mid } else { high = mid }
        }
        return low
    }

    // The IME can temporarily replace several rows before the outline commits the edit.
    private func displayLine(at offset: Int) -> Int {
        guard let pending, offset > pending.line.start, let length = textStorage?.length,
              let last = lines.last else { return line(at: offset) }
        if offset <= length - pending.suffix { return line(at: pending.line.start) }
        let originalLength = last.start + outline.rows[last.row].text.utf16.count
        return line(at: originalLength - (length - offset))
    }

    private func selection() -> Selection {
        func part(_ range: NSRange) -> Selection {
            let touched = lineRange(range)
            let first = lines[touched.lowerBound]
            let last = lines[touched.upperBound]
            return Selection(outline.rows[first.row].id, range.location - first.start,
                             through: outline.rows[last.row].id, end: NSMaxRange(range) - last.start,
                             outline: isOutlineMode, reversed: selectingUp)
        }
        var result = part(selectedRange())
        if selectedRanges.count > 1 { result.additional = selectedRanges.dropFirst().map { part($0.rangeValue) } }
        return result
    }

    // A selection ending at a line break travels with that line, even after reordering.
    private func lineRange(_ range: NSRange) -> ClosedRange<Int> {
        let end = NSMaxRange(range)
        let last = range.length > 0 && selectingUp == nil ? end - 1 : end
        return line(at: range.location)...line(at: last)
    }

    var selectedLines: ClosedRange<Int> { lineRange(selectedRange()) }

    // Merge adjacent selections, never the intervening unselected rows.
    var selectedLineGroups: [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        for value in selectedRanges {
            let range = lineRange(value.rangeValue)
            if let last = result.last, range.lowerBound <= last.upperBound + 1 {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        assert(!result.isEmpty)
        return result
    }

    private func textRange(_ range: ClosedRange<Int>, includingBreak: Bool = false) -> NSRange {
        assert(lines.indices.contains(range.lowerBound) && lines.indices.contains(range.upperBound))
        let start = lines[range.lowerBound].start
        let last = lines[range.upperBound]
        let end = includingBreak && range.upperBound + 1 < lines.count
            ? lines[range.upperBound + 1].start : last.start + outline.rows[last.row].text.utf16.count
        return NSRange(location: start, length: end - start)
    }

    private func hasChildren(_ row: Int) -> Bool {
        row + 1 < outline.rows.count && outline.rows[row + 1].depth > outline.rows[row].depth
    }

    private func branch(_ index: Int) -> Range<Int> {
        let rows = outline.rows
        let end = rows[(index + 1)...].firstIndex { $0.depth <= rows[index].depth } ?? rows.count
        return index..<end
    }

    private func scope(containing caret: Selection) -> Range<Int> {
        let rows = outline.rows
        // Undo may remove the focused row or restore a selection outside it.
        while let focusID {
            if let root = rows.firstIndex(where: { $0.id == focusID }), rows[root].depth == focusPath.count - 1 {
                let range = branch(root)
                if rows[range].contains(where: { $0.id == caret.first }),
                   caret.last == caret.first || rows[range].contains(where: { $0.id == caret.last }) {
                    return range
                }
            }
            leaveFocus()
        }
        return rows.indices
    }

    private func reveal(_ id: UInt64) {
        guard !folded.isEmpty, let index = outline.rows.firstIndex(where: { $0.id == id }) else { return }
        var depth = outline.rows[index].depth
        for row in outline.rows[..<index].reversed() {
            if depth == 0 { break }
            if row.depth < depth {
                folded.remove(row.id)
                depth = row.depth
            }
        }
    }

    private func stopMotion() {
        rowMotion?.stop()
        rowMotion = nil
    }

    private func present(_ new: Outline, at caret: Selection, motion: RowMotion.Change? = nil) {
        rowDrag = nil
        let transition = motion.flatMap { RowMotion(editor: self, change: $0, previous: rowMotion) }
        stopMotion()
        typingEnd = nil
        let oldRows = outline.rows
        let oldLines = lines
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
        var hiddenBelow = Int.max
        var offset = 0
        for i in range where new.rows[i].depth <= hiddenBelow {
            let row = new.rows[i]
            deepestLevel = max(deepestLevel, row.depth - base)
            let parent = hasChildren(i)
            let controls = RowLayout.Controls(parent: parent, collapsed: parent && folded.contains(row.id),
                                              focused: row.id == focusID)
            hiddenBelow = controls.collapsed ? row.depth : Int.max
            lines.append(Line(row: i, start: offset, controls: controls))
            offset += row.text.utf16.count + 1
        }

        // The IME may have changed storage already; only reuse paragraphs on structural edits.
        var first = 0, oldEnd = oldLines.count, end = lines.count
        if motion != nil, styledWidth == bounds.width, oldRows[oldLines[0].row].depth == base {
            func same(_ a: Int, _ b: Int) -> Bool {
                let old = oldRows[oldLines[a].row], row = new.rows[lines[b].row]
                return old.id == row.id && old.depth == row.depth && oldLines[a].controls == lines[b].controls
                    && old.text.utf8.elementsEqual(row.text.utf8)
            }
            // The last paragraph can gain or lose its newline.
            while first + 1 < min(oldEnd, end), same(first, first) { first += 1 }
            // Refresh the fragment that also owns the trailing blank when its indent changes.
            if first > 0, first == end - 1, new.rows[lines[first].row].text.isEmpty { first -= 1 }
            while oldEnd > first, end > first, same(oldEnd - 1, end - 1) {
                oldEnd -= 1
                end -= 1
            }
        }

        let body = NSMutableAttributedString()
        var styles: [Int: [NSAttributedString.Key: Any]] = [:]
        // Consecutive rows at one depth share a paragraph style. Build one attributed run.
        var depth = base
        var run = ""
        func appendRun() {
            let attrs = styles[depth] ?? attributes(for: depth - base)
            styles[depth] = attrs
            body.append(NSAttributedString(string: run, attributes: attrs))
            run = ""
        }
        for i in first..<end {
            let row = new.rows[lines[i].row]
            if row.depth != depth {
                appendRun()
                depth = row.depth
            }
            run += row.text
            if i + 1 < lines.count { run += "\n" }
        }
        appendRun()
        workspace?.decorate(body, resolve: resolveAsset)
        // AppKit briefly puts the insertion point at the end while replacing the document.
        styledWidth = bounds.width
        restoringTree = true
        defer { restoringTree = false }
        // TextKit lays out the final empty paragraph using typing attributes.
        if let last = lines.last { useTypingStyle(of: last) }
        if let storage = textStorage {
            let start = lines[first].start
            let limit = oldEnd < oldLines.count ? oldLines[oldEnd].start : storage.length
            storage.replaceCharacters(in: NSRange(location: start, length: limit - start), with: body)
        }
        restore(caret)
        layoutSubtreeIfNeeded()
        // A scrollbar can narrow the text and wrap it again after the indents change.
        if styledWidth != bounds.width {
            refreshIndents()
            layoutSubtreeIfNeeded()
        }
        // Restoring paragraph spacing can move the caret below the visible bottom edge.
        repairTrailingBlank()
        // Dropping far from the caret should leave the viewport at the destination.
        if motion?.dropID == nil { scrollRangeToVisible(selectedRange()) }
        // Even a single-character undo can leave the viewport short of a visible row.
        // Only refresh if the next fragment is already on screen.
        if let manager = textLayoutManager,
           let end = manager.textViewportLayoutController.viewportRange?.endLocation,
           end.compare(manager.documentRange.endLocation) == .orderedAscending,
           let next = manager.textLayoutFragment(for: end),
           next.layoutFragmentFrame.minY + textContainerOrigin.y < visibleRect.maxY {
            refreshViewportAndCaret()
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        if let transition {
            let started = transition.play(in: self, selection: caret.first) { [weak self, weak transition] in
                guard let self, let transition, self.rowMotion === transition else { return }
                self.stopMotion()
            }
            if started { rowMotion = transition }
        }
    }

    private func restore(_ caret: Selection) {
        isOutlineMode = caret.outline
        selectingUp = caret.reversed
        selectionHistory.removeAll()
        func range(for part: Selection) -> NSRange? {
            guard let first = lines.firstIndex(where: { outline.rows[$0.row].id == part.first }),
                  let last = lines.firstIndex(where: { outline.rows[$0.row].id == part.last }) else { return nil }
            let a = lines[first], b = lines[last]
            // Row selection runs from before the first row to after the last, even when they cross.
            if isOutlineMode && last < first {
                if last + 1 == first { return NSRange(location: a.start, length: 0) }
                if caret.additional.isEmpty { selectingUp = !(part.reversed ?? false) }
                return textRange((last + 1)...(first - 1), includingBreak: selectingUp == nil)
            }
            let start = a.start + min(part.start, outline.rows[a.row].text.utf16.count)
            let length = outline.rows[b.row].text.utf16.count
            let end = b.start + min(part.end, lines.last?.row == b.row ? length : length + 1)
            return NSRange(location: min(start, end), length: abs(end - start))
        }
        guard let primary = range(for: caret) else { return }
        if caret.additional.isEmpty {
            setSelectedRange(primary)
        } else {
            // A dragged endpoint may also reorder or overlap disjoint text selections.
            let parts = [primary] + caret.additional.compactMap(range(for:))
            var ranges: [NSRange] = []
            for part in parts.sorted(by: { $0.location < $1.location }) {
                if let last = ranges.last, part.location < NSMaxRange(last) || part.location == last.location {
                    ranges[ranges.count - 1] = NSUnionRange(last, part)
                } else {
                    ranges.append(part)
                }
            }
            setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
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

    private func replaceTree(_ tree: Outline, at caret: Selection, name: String, original: Selection? = nil,
                             motion: RowMotion.Change? = nil, restoringIDs: [UInt64: String]? = nil) {
        let previous = outline
        let before = original ?? selection()
        let ids = workspace?.ids
        if let restoringIDs { workspace?.ids = restoringIDs } else { workspace?.updateIDs(tree.rows) }
        record(name) { $0.replaceTree(previous, at: before, name: name, motion: motion, restoringIDs: ids) }
        present(tree, at: caret, motion: motion)
        onWorkspaceChange?()
    }

    private func changeText(_ text: String, at row: Int, before: Selection, typing: Bool = false,
                            restore caret: Selection? = nil) {
        let old = outline.rows[row].text
        guard !old.utf8.elementsEqual(text.utf8) else { return }
        do {
            try outline.setText(text, at: row)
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

    // A split in a parent inserts its later parts after its children. Keep the live
    // position as a stable row ID, a part number and a UTF-16 column until commit.
    private typealias InputPoint = (id: UInt64, part: Int, column: Int)
    private typealias InputRange = (first: InputPoint, last: InputPoint?)

    private func inputRange(_ range: NSRange, in storage: NSTextStorage) -> InputRange {
        let first = inputPoint(at: range.location, in: storage)
        let last = range.length == 0 ? nil : inputPoint(at: NSMaxRange(range), in: storage)
        return (first, last)
    }

    private func inputPoint(at position: Int, in storage: NSTextStorage) -> InputPoint {
        let line = lines[displayLine(at: position)]
        let id = outline.rows[line.row].id
        if let pending, position > storage.length - pending.suffix, let last = lines.last {
            let length = last.start + outline.rows[last.row].text.utf16.count
            return (id, 0, length - (storage.length - position) - line.start)
        }
        let prefix = storage.mutableString.substring(with: NSRange(location: line.start, length: position - line.start))
        let parts = prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return (id, parts.count - 1, parts.last?.utf16.count ?? 0)
    }

    private func resolve(_ range: InputRange, in tree: Outline) -> Selection? {
        guard let first = rowID(for: range.first, in: tree) else { return nil }
        guard let end = range.last else { return Selection(first, range.first.column) }
        guard let last = rowID(for: end, in: tree) else { return nil }
        return Selection(first, range.first.column, through: last, end: end.column)
    }

    private func rowID(for point: InputPoint, in tree: Outline) -> UInt64? {
        guard let first = tree.rows.firstIndex(where: { $0.id == point.id }) else { return nil }
        let depth = tree.rows[first].depth
        let siblings = tree.rows[first...].lazy.prefix { $0.depth >= depth }.filter { $0.depth == depth }
        let row = siblings.dropFirst(point.part).first
        guard let row, point.column >= 0, point.column <= row.text.utf16.count else { return nil }
        return row.id
    }

    private func commitRange(_ range: NSRange, in storage: NSTextStorage) -> NSRange? {
        let target = inputRange(range, in: storage)
        let selected = inputRange(selectedRange(), in: storage)
        let original = storage.mutableString.substring(with: range)
        unmarkText()
        guard !hasMarkedText(), pending == nil,
              let mapped = resolve(target, in: outline),
              let left = lines.first(where: { outline.rows[$0.row].id == mapped.first }),
              let right = lines.first(where: { outline.rows[$0.row].id == mapped.last }) else { return nil }
        // unmarkText moves to the end of the mark. A redirected edit starts with the original selection.
        if let cursor = resolve(selected, in: outline) { restore(cursor) }
        let start = left.start + mapped.start
        let end = right.start + mapped.end
        // A parent split may have moved one end past the other or inserted intervening rows.
        let expected = original.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\n")
        guard end <= storage.length, end - start == expected.utf16.count else { return nil }
        let result = NSRange(location: start, length: end - start)
        guard storage.mutableString.substring(with: result).utf8.elementsEqual(expected.utf8) else { return nil }
        return result
    }

    private func beginInput(_ range: NSRange) -> NSRange? {
        guard !isOutlineMode else { return nil }
        var target = range
        if inputDepth == 0, range.location != NSNotFound, let pending, hasMarkedText(), let storage = textStorage {
            guard (0...storage.length).contains(range.location),
                  (0...(storage.length - range.location)).contains(range.length) else { return nil }
            if range.location < pending.line.start || NSMaxRange(range) > storage.length - pending.suffix {
                guard let mapped = commitRange(range, in: storage) else { return nil }
                target = mapped
            }
        }
        inputDepth += 1
        return target
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard let replacementRange = beginInput(replacementRange) else { return }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        inputDepth -= 1
        commitInput()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard let replacementRange = beginInput(replacementRange) else { return }
        super.insertText(string, replacementRange: replacementRange)
        inputDepth -= 1
        commitInput()
    }

    override func unmarkText() {
        // AppKit may remove then reinsert marked text while unmarking it.
        inputDepth += 1
        super.unmarkText()
        inputDepth -= 1
        commitInput()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        guard pending != nil, inputDepth == 0, hasMarkedText() else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
            return
        }
        // AppKit unmarks inside this call. Keep its original UTF-16 offsets valid
        // until it has applied the selection, then map CRLF to the saved LF.
        inputDepth += 1
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
        inputDepth -= 1
        commitInput()
    }

    func finishComposition() {
        if hasMarkedText() {
            unmarkText()
            inputContext?.discardMarkedText()
        }
        commitInput()
    }

    override func didChangeText() {
        selectionHistory.removeAll()
        super.didChangeText()
        if let last = lines.last, textStorage?.mutableString.hasSuffix("\n") == true {
            useTypingStyle(of: last)
        }
        if pending != nil { window?.invalidateCursorRects(for: self) }
        commitInput()
    }

    // Preserve a visible caret without pulling the user back after scrolling away.
    private func caretVisible(inHeight height: CGFloat) -> Bool {
        guard !restoringTree, window != nil else { return false }
        let top = visibleRect.minY
        return subviews.contains { $0 is NSTextInsertionIndicator && !$0.isHidden &&
            top <= $0.frame.midY && $0.frame.midY <= top + height }
    }

    private func refreshViewportAndCaret() {
        // TextKit can leave the insertion point hidden even after drawing the new fragments.
        textLayoutManager?.textViewportLayoutController.layoutViewport()
        updateInsertionPointStateAndRestartTimer(false)
    }

    private func revealCaretAfterResize() {
        // A taller clip can extend past the document. Constrain it before TextKit
        // measures the newly exposed paragraphs and revises the document height.
        if visibleRect.maxY > bounds.maxY { scroll(visibleRect.origin) }
        layoutSubtreeIfNeeded()
        scrollRangeToVisible(selectedRange())
        // Newly visible paragraphs can change height. Reveal the final position
        // and let TextKit place the caret in the updated viewport.
        layoutSubtreeIfNeeded()
        scrollRangeToVisible(selectedRange())
        textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        let keepCaret = oldSize != visibleRect.size && caretVisible(inHeight: oldSize.height)
        super.resize(withOldSuperviewSize: oldSize)
        if !restoringTree, inputDepth == 0, styledWidth != bounds.width { refreshIndents() }
        if keepCaret { revealCaretAfterResize() }
    }

    override func layout() {
        if !restoringTree, inputDepth == 0, styledWidth != bounds.width {
            refreshIndents()
        }
        let previous = bounds.size
        super.layout()
        guard !restoringTree else { return }
        // A long document can reach its last paragraph for the first time while scrolling.
        if inputDepth == 0, pending == nil, lines.last?.start == textStorage?.length {
            repairTrailingBlank()
        }
        // When the first scrollbar appears, the nested resize sees the caret before rewrapping.
        if bounds.width < previous.width, previous.height <= visibleRect.height {
            scrollRangeToVisible(selectedRange())
            refreshViewportAndCaret()
        }
    }

    private func refreshIndents() {
        let oldWidth = styledWidth
        styledWidth = bounds.width
        func changed(_ depth: Int) -> Bool {
            indent(for: depth, width: oldWidth) != indent(for: depth)
        }
        // Most resizes leave every paragraph below the indent limit.
        guard changed(deepestLevel), let storage = textStorage, let last = lines.last else { return }
        let base = outline.rows[lines[0].row].depth
        // TextKit draws the last empty row in the preceding paragraph, even if only the empty row moved.
        let redrawTail = last.start == storage.length && changed(outline.rows[last.row].depth - base)
        let originalEnd = NSMaxRange(NSRange(location: last.start, length: outline.rows[last.row].text.utf16.count))
        var end = storage.length
        storage.beginEditing()
        for line in lines.reversed() {
            var start = line.start
            if let pending, line.row > pending.line.row {
                // A marked replacement can span multiple rows. Only the suffix retains its offsets from the end.
                if line.row <= pending.lastRow { continue }
                start = storage.length - (originalEnd - line.start)
            }
            assert(start >= 0 && start <= end)
            let depth = outline.rows[line.row].depth - base
            if start < end, changed(depth) || (redrawTail && end == storage.length) {
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(for: depth),
                                     range: NSRange(location: start, length: end - start))
            }
            end = start
        }
        storage.endEditing()
        if let pending { useTypingStyle(of: pending.line) }
        else if last.start == storage.length { useTypingStyle(of: last) }
        updateInsertionPointStateAndRestartTimer(false)
    }

    // The extra line can overlap the preceding paragraph or lose its spacing after an indent.
    private func repairTrailingBlank() {
        // The viewport and document height can lag by one edit. Include a partially
        // visible last line even when the estimated bottom still lies below the clip.
        guard textStorage?.mutableString.hasSuffix("\n") == true,
              let manager = textLayoutManager,
              let newline = manager.location(manager.documentRange.endLocation, offsetBy: -1),
              manager.textViewportLayoutController.viewportRange?.contains(newline) == true ||
                visibleRect.maxY >= bounds.maxY - textContainerInset.height - RowLayout.lineHeight else { return }
        let range = NSTextRange(location: newline)
        manager.ensureLayout(for: range)
        guard let parts = manager.textLayoutFragment(for: newline)?.textLineFragments,
              let extra = parts.last, extra.characterRange.length == 0,
              let previous = parts.dropLast().last,
              extra.typographicBounds.minY - previous.typographicBounds.minY < RowLayout.lineHeight else { return }

        // Only follow a caret that was fully visible before the paragraph gap was restored.
        let visible = visibleRect
        let caret = subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden &&
            $0.frame.minY >= visible.minY && $0.frame.maxY <= visible.maxY }

        // Measure with the final paragraph's typing style without changing NSTextView's selection.
        let current = manager.textSelections
        let tail = NSTextSelection(manager.documentRange.endLocation, affinity: .downstream)
        var attributes = typingAttributes
        // Apply the missing gap to this measurement only, never to the next keystroke.
        if let style = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            style.paragraphSpacingBefore = style.paragraphSpacing
            attributes[.paragraphStyle] = style
        }
        tail.typingAttributes = attributes
        manager.textSelections = [tail]
        manager.ensureLayout(for: range)
        manager.textSelections = current
        // Restoring the real selection can reset the final fragment to the document origin.
        manager.ensureLayout(for: range)
        updateInsertionPointStateAndRestartTimer(false)
        if !restoringTree, let caret, caret.frame.maxY > visibleRect.maxY {
            scrollRangeToVisible(selectedRange())
        }
    }

    private func sourceText(_ storage: NSTextStorage, _ range: NSRange) -> String {
        workspace?.source(storage, range: range) ?? storage.mutableString.substring(with: range)
    }

    private func commitInput() {
        guard inputDepth == 0, !hasMarkedText(), let (line, lastRow, suffix, before, typing) = pending,
              let storage = textStorage else { return }
        // The unchanged suffix bounds the edit even when the input method commits multiple lines.
        let end = storage.length - suffix
        guard end >= line.start, end <= storage.length else {
            pending = nil
            present(outline, at: before)
            return
        }
        let text = sourceText(storage, NSRange(location: line.start, length: end - line.start))
        if lastRow == line.row && !text.contains(where: \.isNewline) {
            pending = nil
            changeText(text, at: line.row, before: before, typing: typing)
            if lines.last?.start == storage.length {
                repairTrailingBlank()
            } else if suffix == 0, !typing || before.start == 0,
                      visibleRect.maxY >= bounds.maxY - textContainerInset.height {
                // Measure the final paragraph before AppKit sizes the scroll view. A stale
                // height can hide the caret while wrapping or toggling the scrollbar.
                textLayoutManager?.textViewportLayoutController.layoutViewport()
            }
        } else {
            let selected = inputRange(selectedRange(), in: storage)
            pending = nil
            let parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            if outline.rows[line.row...lastRow].elementsEqual(parts, by: { $0.text.utf8.elementsEqual($1.utf8) }) {
                // The composition ended without changing the tree. Keep its final caret, not the old selection.
                present(outline, at: resolve(selected, in: outline) ?? before)
                return
            }
            do {
                guard outline.rows[line.row].id != focusID,
                      let (tree, id) = try outline.editing(.replace, line.row...lastRow, parts.joined(separator: "\n")) else {
                    present(outline, at: before)
                    return
                }
                let caret = resolve(selected, in: tree) ?? Selection(id, parts.last?.utf16.count ?? 0)
                replaceTree(tree, at: caret, name: "입력", original: before)
            } catch {
                present(outline, at: before)
                presentError(error)
            }
        }
    }

    override func shouldChangeText(in affected: NSRange, replacementString value: String?) -> Bool {
        guard !isOutlineMode else { return false }
        rowDrag = nil
        stopMotion()
        guard let value else { return super.shouldChangeText(in: affected, replacementString: value) }
        // Marked text can already have shifted the start of the following line.
        guard let storage = textStorage, (0...storage.length).contains(affected.location),
              (0...(storage.length - affected.location)).contains(affected.length) else { return false }
        let encoded: String
        do { encoded = try workspace?.literal(value) ?? value }
        catch { warn(error.localizedDescription); return false }
        let crossesLine = storage.mutableString.rangeOfCharacter(from: .newlines, range: affected).location != NSNotFound
        let insertsLine = value.contains(where: { $0.isNewline })
        if crossesLine || insertsLine {
            if let pending {
                // AppKit may remove and reinsert newlines inside the mark while unmarking it.
                if affected.location < pending.line.start || NSMaxRange(affected) > storage.length - pending.suffix {
                    guard inputDepth == 0, let target = commitRange(affected, in: storage) else { return false }
                    inputContext?.discardMarkedText()
                    replace(target, with: encoded)
                    return false
                }
            } else if hasMarkedText() || (inputDepth > 0 && affected != selectedRange()) {
                // Let TextKit adjust a selection outside the replacement before rebuilding the tree.
                guard !protect(affected) else { return false }
            } else {
                if caseSelection != nil {
                    caseSelection = NSRange(location: affected.location, length: value.utf16.count)
                }
                replace(affected, with: encoded)
                return false
            }
        }
        guard super.shouldChangeText(in: affected, replacementString: value) else { return false }
        if pending == nil {
            let typing = inputDepth > 0 && affected.length == 0 && affected == selectedRange() && value.count == 1
            let first = lines[line(at: affected.location)]
            let last = crossesLine ? lines[line(at: NSMaxRange(affected))] : first
            let suffix = storage.length - last.start - outline.rows[last.row].text.utf16.count
            pending = (first, last.row, suffix, selection(), typing)
        }
        if let pending { useTypingStyle(of: pending.line) }
        return true
    }

    private func protect(_ range: NSRange) -> Bool {
        let first = line(at: range.location)
        let last = line(at: NSMaxRange(range))
        guard first < last else { return false }
        for i in first..<last where lines[i + 1].row > lines[i].row + 1 {
            let id = outline.rows[lines[i].row].id
            folded.remove(id)
            present(outline, at: Selection(id, outline.rows[lines[i].row].text.utf16.count))
            protectedKey = NSApp.currentEvent?.type == .keyDown ? NSApp.currentEvent?.keyCode : nil
            warn("접힌 내용을 펼쳤습니다. 내용을 확인한 뒤 다시 선택하세요.")
            return true
        }
        if outline.rows[lines[first].row].id == focusID {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return true
        }
        return false
    }

    private func warn(_ text: String) {
        window?.subtitle = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.window?.subtitle == text { self?.window?.subtitle = "" }
        }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func wordRange(_ range: NSRange) -> NSRange {
        let paragraph = textRange(selectedLines)
        guard paragraph.length > 0 else { return range }
        var probe = range
        // At the end of a row TextKit otherwise selects the newline as a word.
        if range.length == 0, range.location == NSMaxRange(paragraph), let source = textStorage?.mutableString {
            probe = source.rangeOfComposedCharacterSequence(at: range.location - 1)
        }
        let word = selectionRange(forProposedRange: probe, granularity: .selectByWord)
        let clipped = NSIntersectionRange(word, paragraph)
        return clipped.length == 0 ? range : NSUnionRange(range, clipped)
    }

    private func sentenceRange(_ range: NSRange) -> NSRange {
        guard let source = textStorage?.mutableString else { return range }
        let paragraph = textRange(selectedLines)
        var result = range
        source.enumerateSubstrings(in: paragraph, options: [.bySentences, .substringNotRequired]) {
            _, sentence, enclosing, stop in
            if enclosing.location > NSMaxRange(range) { stop.pointee = true }
            let atEnd = range.location == NSMaxRange(paragraph) && range.location == NSMaxRange(enclosing)
            if NSIntersectionRange(enclosing, range).length > 0 ||
                (range.length == 0 && (NSLocationInRange(range.location, enclosing) || atEnd)) {
                result = NSUnionRange(result, sentence)
            }
        }
        return result
    }

    private func selectRange(_ range: NSRange) {
        setSelectedRange(range)
        scrollRangeToVisible(range)
        if isOutlineMode { needsDisplay = true }
    }

    override func selectAll(_ sender: Any?) {
        if isOutlineMode {
            selectingUp = false
            selectRange(textRange(0...(lines.count - 1)))
        } else {
            super.selectAll(sender)
        }
    }

    override func selectWord(_ sender: Any?) {
        finishComposition()
        selectRange(wordRange(selectedRange()))
    }

    @objc func selectSentence(_ sender: Any?) {
        finishComposition()
        selectRange(sentenceRange(selectedRange()))
    }

    override func selectParagraph(_ sender: Any?) {
        finishComposition()
        selectRange(textRange(selectedLines, includingBreak: !isOutlineMode))
    }

    @objc func selectBranch(_ sender: Any?) {
        finishComposition()
        selectRange(textRange(branchLines(selectedLines), includingBreak: !isOutlineMode))
    }

    @objc func expandSelection(_ sender: Any?) {
        finishComposition()
        let previous = selectedRange()
        let rows = selectedLines
        var next = previous
        if !isOutlineMode {
            next = wordRange(previous)
            if next == previous { next = sentenceRange(previous) }
            if next == previous { next = NSUnionRange(previous, textRange(rows, includingBreak: true)) }
        }
        if next == previous { next = NSUnionRange(previous, textRange(branchLines(rows), includingBreak: !isOutlineMode)) }
        if next == previous {
            let depth = outline.rows[lines[rows.lowerBound].row].depth
            let parent = lines[..<rows.lowerBound].lastIndex { outline.rows[$0.row].depth < depth }
            let expanded = parent.map { branchLines($0...rows.upperBound) } ?? 0...lines.index(before: lines.endIndex)
            next = textRange(expanded, includingBreak: !isOutlineMode)
        }
        guard NSUnionRange(previous, next) == next, previous != next else { return }
        if selectionHistory.last != previous { selectionHistory = [previous] }
        selectionHistory.append(next)
        selectRange(next)
    }

    @objc func contractSelection(_ sender: Any?) {
        guard selectionHistory.count > 1, selectionHistory.last == selectedRange() else { return }
        selectionHistory.removeLast()
        if let previous = selectionHistory.last { selectRange(previous) }
    }

    @objc func toggleOutlineMode(_ sender: Any?) {
        finishComposition()
        stopMotion()
        if isOutlineMode, selectingUp != nil, selectedRanges.count == 1 {
            let range = textRange(selectedLines, includingBreak: true)
            isOutlineMode = false
            selectRange(range)
        } else {
            isOutlineMode.toggle()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if rowDrag != nil { rowDrag = nil }
        else if hasMarkedText() { super.cancelOperation(sender) }
        else { toggleOutlineMode(sender) }
    }

    private func navigateRows(up: Bool, extend: Bool, toEdge: Bool = false) {
        assert(isOutlineMode)
        let range = selectedLines
        let reversed = selectingUp ?? false
        let anchor = reversed ? range.upperBound : range.lowerBound
        let head = (extend ? reversed : up) ? range.lowerBound : range.upperBound
        let limit = lines.index(before: lines.endIndex)
        let next = up ? (toEdge ? 0 : max(0, head - 1)) : (toEdge ? limit : min(limit, head + 1))
        selectingUp = extend && next < anchor
        let result = extend ? min(anchor, next)...max(anchor, next) : next...next
        setSelectedRange(textRange(result))
        scrollRangeToVisible(textRange(next...next))
        needsDisplay = true
    }

    override func moveUp(_ sender: Any?) {
        if isOutlineMode { navigateRows(up: true, extend: false) } else { super.moveUp(sender) }
    }

    override func moveDown(_ sender: Any?) {
        if isOutlineMode { navigateRows(up: false, extend: false) } else { super.moveDown(sender) }
    }

    override func moveUpAndModifySelection(_ sender: Any?) {
        if isOutlineMode { navigateRows(up: true, extend: true) } else { super.moveUpAndModifySelection(sender) }
    }

    override func moveDownAndModifySelection(_ sender: Any?) {
        if isOutlineMode { navigateRows(up: false, extend: true) } else { super.moveDownAndModifySelection(sender) }
    }

    override func moveLeft(_ sender: Any?) {
        if isOutlineMode { collapseRow(sender) } else { super.moveLeft(sender) }
    }

    override func moveRight(_ sender: Any?) {
        if isOutlineMode { expandRow(sender) } else { super.moveRight(sender) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.shift, .control, .option, .command]) == .command {
            switch event.charactersIgnoringModifiers {
            case "]": indentRow(nil); return true
            case "[": outdentRow(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.isARepeat && protectedKey == event.keyCode { return }
        protectedKey = nil
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        if event.keyCode == 53, flags.isEmpty, !hasMarkedText() {
            if !event.isARepeat { cancelOperation(nil) }
            return
        }
        if isOutlineMode, let key = event.specialKey {
            if flags == .option, key == .leftArrow || key == .rightArrow {
                let range = textRange(selectedLines)
                isOutlineMode = false
                setSelectedRange(NSRange(location: key == .leftArrow ? range.location : NSMaxRange(range), length: 0))
                scrollRangeToVisible(selectedRange())
                return
            }
            if flags == .command || flags == [.shift, .command], key == .upArrow || key == .downArrow {
                navigateRows(up: key == .upArrow, extend: flags.contains(.shift), toEdge: true)
                return
            }
        }
        super.keyDown(with: event)
    }

    private func replace(_ range: NSRange, with value: String, newline: Bool = false) {
        guard !protect(range) else { return }
        let a = lines[line(at: range.location)]
        let b = lines[line(at: NSMaxRange(range))]
        let first = outline.rows[a.row]
        let last = outline.rows[b.row]
        let start = range.location - a.start
        let end = NSMaxRange(range) - b.start
        guard let left = Range(NSRange(location: 0, length: start), in: first.text),
              let right = Range(NSRange(location: end, length: last.text.utf16.count - end), in: last.text) else { return }
        let inserted = value.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
        let replacement = inserted.joined(separator: "\n")
        // A successful identical replacement still consumes the selection. A rejected edit must not.
        if range.length == replacement.utf16.count, let storage = textStorage,
           sourceText(storage, range).utf8.elementsEqual(replacement.utf8) {
            typingEnd = nil
            let caret = NSRange(location: NSMaxRange(range), length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
            return
        }
        let text = first.text[left] + replacement + last.text[right]
        let offset = (inserted.count > 1 ? 0 : start) + (inserted.last?.utf16.count ?? 0)
        let split = newline && a.row == b.row
        let child = start > 0 && a.controls.parent && !a.controls.collapsed
        let op: Edit = split ? (child ? .splitChild : .split) : .replace
        perform(op, range: a.row...b.row, text: String(text), offset: offset)
    }

    private func perform(_ op: Edit, range: ClosedRange<Int>, text: String = "", offset: Int) {
        guard isEditable else { return }
        if focusID != nil, range.lowerBound == lines[0].row,
           op != .firstChild, op != .splitChild, !(op == .replace && !text.contains("\n")) {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return
        }
        do {
            guard let (tree, id) = try outline.editing(op, range, text) else { return }
            let motion: RowMotion.Change?
            switch op {
            case .split, .splitChild, .firstChild, .newRow:
                let first = tree.rows[range.lowerBound].id
                motion = .lineBreak(first == outline.rows[range.lowerBound].id ? id : first)
            case .backspace:
                motion = .lineBreak(outline.rows[range.lowerBound].id)
            default:
                motion = nil
            }
            replaceTree(tree, at: Selection(id, offset), name: op == .backspace ? "행 합치기" : "편집",
                        motion: motion)
        } catch {
            presentError(error)
        }
    }

    // AppKit expands the selection to whole words. When we handle the multiline
    // replacement ourselves, AppKit reselects those words using their old length.
    private func changeCase(_ transform: (String) -> String, _ action: () -> Void) {
        finishComposition()
        let range = selectedRange()
        // AppKit's plain-string case conversion would drop attachment attributes.
        if let workspace, let storage = textStorage {
            let target = range.length == 0 ? wordRange(range) : range
            let source = sourceText(storage, target)
            if workspace.parts(in: source).contains(where: { $0.type != .text }) {
                let changed = transform(source)
                let old = outline
                replace(target, with: changed)
                if old !== outline {
                    selectRange(NSRange(location: target.location, length: changed.utf16.count))
                }
                return
            }
        }
        guard line(at: range.location) != line(at: NSMaxRange(range)), let storage = textStorage else {
            action()
            return
        }
        let length = storage.length
        caseSelection = range
        defer { caseSelection = nil }
        action()
        if storage.length != length, let caseSelection, NSMaxRange(caseSelection) <= storage.length {
            setSelectedRange(caseSelection)
        }
    }

    override func uppercaseWord(_ sender: Any?) { changeCase({ $0.uppercased() }) { super.uppercaseWord(sender) } }
    override func lowercaseWord(_ sender: Any?) { changeCase({ $0.lowercased() }) { super.lowercaseWord(sender) } }
    override func capitalizeWord(_ sender: Any?) { changeCase({ $0.capitalized }) { super.capitalizeWord(sender) } }

    override func insertNewline(_ sender: Any?) {
        finishComposition()
        if isOutlineMode { newRow(sender); return }
        let range = selectedRange()
        let line = lines[line(at: range.location)]
        let row = outline.rows[line.row]
        let secondary = range.length == 0 ? selectedRanges.dropFirst() : []
        if range.length == 0 && range.location == line.start + row.text.utf16.count &&
            (row.id == focusID || (hasChildren(line.row) && !folded.contains(row.id))) {
            perform(.firstChild, range: line.row...line.row, offset: 0)
        } else {
            replace(range, with: "\n", newline: true)
        }
        // Keep the other selections only when Return inserted a break in place.
        let caret = selectedRange()
        if !secondary.isEmpty, caret.location == range.location + 1 {
            let shifted = secondary.map { value in
                let part = value.rangeValue
                return NSValue(range: NSRange(location: part.location + 1, length: part.length))
            }
            setSelectedRanges([NSValue(range: caret)] + shifted, affinity: .downstream, stillSelecting: false)
        }
    }

    private var selectedParts: [NSRange] {
        selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
    }

    // NSTextView accepts programmatic selections between the UTF-16 halves of an emoji.
    // Reject the whole edit before extracting a substring could introduce U+FFFD.
    private func validSelection(_ ranges: [NSRange], in source: NSString) -> Bool {
        func boundary(_ index: Int) -> Bool {
            index == source.length || !CFStringIsSurrogateLowCharacter(source.character(at: index))
        }
        var end = 0
        for range in ranges {
            guard range.location >= end, range.length <= source.length - range.location,
                  boundary(range.location), boundary(NSMaxRange(range)) else { return false }
            end = NSMaxRange(range)
        }
        return true
    }

    // A paste inserts once at the first selection. Delete leaves the caret at the last.
    // Build each affected paragraph from the original UTF-16 buffer before changing the tree.
    private func editSelections(_ ranges: [NSRange], pasting value: String? = nil) {
        guard isEditable, pending == nil, let primary = ranges.first, let storage = textStorage,
              validSelection(ranges, in: storage.mutableString), !ranges.contains(where: protect) else { return }
        let parts = (value ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let first = lines[line(at: primary.location)]
        if parts.count > 1 && outline.rows[first.row].id == focusID {
            warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
            return
        }
        var edits: [(rows: ClosedRange<Int>, text: String)] = []
        var deletion = Selection(outline.rows[first.row].id, 0)
        var suffix = ""
        var index = 0
        while index < ranges.count {
            let start = lines[line(at: ranges[index].location)]
            var cursor = start.start
            var text = ""
            var end = start
            repeat {
                let range = ranges[index]
                text += sourceText(storage, NSRange(location: cursor, length: range.location - cursor))
                if index == 0 { text += parts.joined(separator: "\n") }
                cursor = NSMaxRange(range)
                end = lines[line(at: cursor)]
                index += 1
            } while index < ranges.count && lines[line(at: ranges[index].location)].row == end.row
            deletion = Selection(outline.rows[start.row].id, text.utf16.count)
            let limit = end.start + outline.rows[end.row].text.utf16.count
            text += sourceText(storage, NSRange(location: cursor, length: limit - cursor))
            if edits.isEmpty && parts.count > 1 {
                // Existing whitespace after the caret is body text, never pasted indentation.
                let prefix = primary.location - start.start
                let boundary = prefix + parts.joined(separator: "\n").utf16.count
                suffix = (text as NSString).substring(from: boundary)
                text = (text as NSString).substring(to: boundary)
            }
            edits.append((start.row...end.row, text))
        }
        do {
            guard let (tree, id) = try outline.replacing(edits, pasting: parts.count > 1, suffix: suffix) else { return }
            var offset = primary.location - first.start + (parts.last?.utf16.count ?? 0)
            if parts.count > 1, let row = tree.rows.first(where: { $0.id == id }) {
                offset = row.text.utf16.count - suffix.utf16.count
                assert(offset >= 0)
            }
            let caret = value == nil ? deletion : Selection(id, offset)
            if tree === outline {
                typingEnd = nil
                restore(caret)
                scrollRangeToVisible(selectedRange())
                return
            }
            replaceTree(tree, at: caret, name: value == nil ? "삭제" : "붙여넣기")
        } catch {
            presentError(error)
        }
    }

    // A full paragraph includes its newline. Deleting it must retain the next
    // row's ID, indentation and children, even if the removed row was its parent.
    private var selectsWholeParagraphs: Bool {
        guard !hasMarkedText(), pending == nil, selectedRanges.count == 1 else { return false }
        let range = selectedRange()
        guard range.length > 0, range.location == lines[line(at: range.location)].start else { return false }
        return NSMaxRange(range) == lines[line(at: NSMaxRange(range))].start
    }

    private func deleteSelectedRanges() -> Bool {
        if isOutlineMode || selectsWholeParagraphs {
            deleteRows(nil)
            return true
        }
        guard selectedRanges.count > 1 else { return false }
        finishComposition()
        let ranges = selectedParts
        guard ranges.count > 1 else { return false }
        editSelections(ranges)
        return true
    }

    override func deleteToBeginningOfLine(_ sender: Any?) {
        if !deleteSelectedRanges() { super.deleteToBeginningOfLine(sender) }
    }

    override func deleteToEndOfLine(_ sender: Any?) {
        if !deleteSelectedRanges() { super.deleteToEndOfLine(sender) }
    }

    override func delete(_ sender: Any?) {
        if !deleteSelectedRanges() { super.delete(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        if !deleteSelectedRanges() { super.deleteForward(sender) }
    }

    override func deleteBackward(_ sender: Any?) {
        if deleteSelectedRanges() { return }
        if selectedRanges.count > 1 {
            super.deleteBackward(sender)
            return
        }
        let selection = selectedRange()
        let i = line(at: selection.location)
        guard !hasMarkedText(), selection.length == 0, lines[i].start == selection.location else {
            super.deleteBackward(sender)
            return
        }
        if i > 0 && lines[i].row > lines[i - 1].row + 1 {
            _ = protect(NSRange(location: selection.location - 1, length: 1))
            return
        }
        let row = lines[i].row
        perform(.backspace, range: row...row, offset: i > 0 ? outline.rows[lines[i - 1].row].text.utf16.count : 0)
    }

    @objc func newRow(_ sender: Any?) {
        finishComposition()
        let line = lines[selectedLines.upperBound]
        if line.controls.focused || (line.controls.parent && !line.controls.collapsed) {
            newChild(sender)
        } else {
            let last = line.controls.collapsed ? branch(line.row).upperBound - 1 : line.row
            perform(.newRow, range: line.row...last, offset: 0)
        }
    }

    @objc func newChild(_ sender: Any?) {
        finishComposition()
        let row = lines[selectedLines.upperBound].row
        perform(.firstChild, range: row...row, offset: 0)
    }

    // Each visible line includes its hidden descendants. Outline commands also
    // include the expanded descendants of every selected parent.
    private func rowRange(_ group: ClosedRange<Int>) -> ClosedRange<Int> {
        let last = isOutlineMode ? branchLines(group).upperBound : group.upperBound
        let stop = last + 1 < lines.count ? lines[last + 1].row : branch(lines[last].row).upperBound
        return lines[group.lowerBound].row...(stop - 1)
    }

    private var selectedRowGroups: [ClosedRange<Int>] {
        var groups: [ClosedRange<Int>] = []
        for group in selectedLineGroups {
            let rows = rowRange(group)
            if let last = groups.last, last.upperBound >= rows.lowerBound {
                groups[groups.count - 1] = last.lowerBound...max(last.upperBound, rows.upperBound)
            } else {
                groups.append(rows)
            }
        }
        return groups
    }

    // In text mode retain the original columns. In outline mode only the
    // roots of copied branches are selected, even when their children are visible.
    private func duplicateSelection(in tree: Outline, groups: [ClosedRange<Int>], ids: [UInt64]) -> Selection {
        assert(groups.count == ids.count)
        var positions: [UInt64: UInt64] = [:]
        var copies: [Selection] = []
        var inserted = 0
        for (range, id) in zip(groups, ids) {
            let first = range.upperBound + 1 + inserted
            assert(tree.rows[first].id == id)
            var last = first
            for source in range {
                let target = first + (source - range.lowerBound)
                let oldID = outline.rows[source].id
                let newID = tree.rows[target].id
                positions[oldID] = newID
                if folded.contains(oldID) { folded.insert(newID) }
                if tree.rows[target].depth <= tree.rows[last].depth { last = target }
            }
            if isOutlineMode {
                copies.append(Selection(id, 0, through: tree.rows[last].id, outline: true, reversed: false))
            }
            inserted += range.count
        }
        if !isOutlineMode {
            let original = selection()
            for part in [original] + original.additional {
                guard let first = positions[part.first], let last = positions[part.last] else { continue }
                copies.append(Selection(first, part.start, through: last, end: part.end))
            }
        }
        guard var result = copies.first else { return selection() }
        result.additional = Array(copies.dropFirst())
        return result
    }

    private func editRows(_ op: Edit) {
        finishComposition()
        guard isEditable else { return }
        let groups = selectedRowGroups
        var edits: [(rows: ClosedRange<Int>, neighbor: String)] = []
        for rows in groups {
            let first = rows.lowerBound
            let root = lines[0].row
            if focusID != nil {
                let outdent = op == .outdent || op == .outdentRows
                let leaves = outdent && outline.rows[rows].contains { $0.depth <= outline.rows[root].depth + 1 }
                if first == root || leaves || (op == .upRows && first == root + 1) {
                    warn("집중한 가지 밖으로 옮기려면 ↖로 먼저 돌아가세요.")
                    return
                }
            }
            var neighbor = ""
            if op == .upRows {
                guard let previous = lines.last(where: { $0.row < first }) else { return }
                neighbor = String(first - previous.row)
            } else if op == .downRows {
                let next = rows.upperBound + 1
                guard let last = lines.last, next <= last.row else { return }
                if folded.contains(outline.rows[next].id) { neighbor = String(branch(next).count) }
            }
            edits.append((rows, neighbor))
        }
        do {
            guard let (tree, ids) = try outline.editingRows(op, edits), let id = ids.first else { return }
            switch op {
            case .deleteRows:
                // At the end of the view the core's neighbor may be folded or outside focus.
                var target = id
                if let first = groups.first, let last = lines.last, first.contains(last.row),
                   let previous = lines.last(where: { $0.row < first.lowerBound }) {
                    target = outline.rows[previous.row].id
                }
                replaceTree(tree, at: Selection(target, 0, outline: isOutlineMode), name: "행 삭제")
            case .duplicate:
                let copies = duplicateSelection(in: tree, groups: groups, ids: ids)
                replaceTree(tree, at: copies, name: "행 복제")
            case .groupRows:
                replaceTree(tree, at: Selection(id, 0), name: "행 묶기", motion: .lineBreak(id))
            default:
                replaceTree(tree, at: selection(), name: "행 이동", motion: .move)
            }
        } catch {
            presentError(error)
        }
    }

    override func insertTab(_ sender: Any?) { indentRow(sender) }
    override func insertBacktab(_ sender: Any?) { outdentRow(sender) }
    @objc func indentRow(_ sender: Any?) { editRows(isOutlineMode ? .indent : .indentRows) }
    @objc func outdentRow(_ sender: Any?) { editRows(isOutlineMode ? .outdent : .outdentRows) }
    @objc func moveRowUp(_ sender: Any?) { editRows(isOutlineMode ? .up : .upRows) }
    @objc func moveRowDown(_ sender: Any?) { editRows(isOutlineMode ? .down : .downRows) }
    @objc func groupRows(_ sender: Any?) { editRows(.groupRows) }
    @objc func duplicateRows(_ sender: Any?) { editRows(.duplicate) }
    @objc func deleteRows(_ sender: Any?) { editRows(.deleteRows) }

    @objc func collapseRow(_ sender: Any?) { fold(true) }
    @objc func expandRow(_ sender: Any?) { fold(false) }
    @objc func collapseCompletely(_ sender: Any?) { fold(true, completely: true) }
    @objc func expandCompletely(_ sender: Any?) { fold(false, completely: true) }

    // The last selected row at minimum depth contains the entire remaining selection.
    private func branchLines(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        let depth = lines[range].reduce(Int.max) { min($0, outline.rows[$1.row].depth) }
        var end = range.upperBound
        while end < lines.count - 1 && outline.rows[lines[end + 1].row].depth > depth { end += 1 }
        return range.lowerBound...end
    }

    private func fold(_ collapse: Bool, at index: Int? = nil, completely: Bool = false) {
        finishComposition()
        let ranges = index.map { [$0...$0] } ?? selectedLineGroups
        var changed: UInt64?
        func apply(_ row: Int) {
            let id = outline.rows[row].id
            guard hasChildren(row), folded.contains(id) != collapse else { return }
            if collapse { folded.insert(id) } else { folded.remove(id) }
            if changed == nil { changed = id }
        }
        for range in ranges {
            if completely {
                let last = lines[branchLines(range).upperBound].row
                for row in lines[range.lowerBound].row..<branch(last).upperBound { apply(row) }
            } else {
                for line in lines[range] { apply(line.row) }
            }
        }
        guard let changed else { return }
        var caret = selection()
        if collapse {
            // Keep endpoints visible so restoring the selection does not reopen a branch.
            func visibleAncestor(_ index: Int) -> UInt64 {
                var row = lines[index].row
                var depth = outline.rows[row].depth
                for i in outline.rows.indices[..<row].reversed() {
                    if depth == 0 { break }
                    guard outline.rows[i].depth < depth else { continue }
                    depth = outline.rows[i].depth
                    if folded.contains(outline.rows[i].id) { row = i }
                }
                return outline.rows[row].id
            }
            let parts = [caret] + caret.additional
            var kept: [Selection] = []
            for (part, value) in zip(parts, selectedRanges) {
                let range = lineRange(value.rangeValue)
                let first = visibleAncestor(range.lowerBound)
                let last = visibleAncestor(range.upperBound)
                if first != part.first && kept.last?.last == first { continue }
                kept.append(Selection(first, first == part.first ? part.start : 0,
                                      through: last, end: last == part.last ? part.end : 0,
                                      outline: isOutlineMode, reversed: selectingUp))
            }
            if let first = kept.first {
                caret = first
                caret.additional = Array(kept.dropFirst())
            }
        }
        present(outline, at: caret, motion: .fold(changed, collapse: collapse))
    }

    @objc func focusInRow(_ sender: Any?) {
        finishComposition()
        focus(on: lines[line(at: selectedRange().location)].row)
    }

    private func focus(on row: Int) {
        let target = outline.rows[row]
        guard target.id != focusID else { return }
        var path = [target.id]
        var depth = target.depth
        for parent in outline.rows[..<row].reversed() {
            if depth <= focusPath.count { break }
            if parent.depth < depth {
                path.append(parent.id)
                depth = parent.depth
            }
        }
        for id in path.reversed() {
            focusPath.append((id, folded.remove(id) != nil))
        }
        present(outline, at: Selection(target.id, 0), motion: .focus)
    }

    private func leaveFocus() {
        if let level = focusPath.popLast(), level.wasFolded { folded.insert(level.id) }
    }

    @objc func focusOutRow(_ sender: Any?) {
        finishComposition()
        guard let focusID else { return }
        leaveFocus()
        present(outline, at: Selection(focusID, 0), motion: .focus)
    }

    @objc func goHome(_ sender: Any?) {
        finishComposition()
        guard let root = focusPath.first else { return }
        while !focusPath.isEmpty { leaveFocus() }
        present(outline, at: Selection(root.id, 0), motion: .focus)
    }

    var editingPasteboard: NSPasteboard { .general }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if isOutlineMode {
            switch item.action {
            case #selector(copy(_:)): return true
            case #selector(cut(_:)), #selector(delete(_:)): return isEditable
            default: break
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    private func copySelection() -> Bool {
        let text: String
        if isOutlineMode {
            text = selectedRowGroups.map { rows in
                let base = outline.rows[rows].map(\.depth).min() ?? 0
                return outline.rows[rows].map {
                    String(repeating: "\t", count: $0.depth - base) + $0.text
                }.joined(separator: "\n")
            }.joined(separator: "\n")
        } else {
            let ranges = selectedParts
            guard let storage = textStorage, validSelection(ranges, in: storage.mutableString) else { return false }
            text = ranges.map { range -> String in
                let value = sourceText(storage, range)
                let first = line(at: range.location)
                let last = line(at: NSMaxRange(range))
                guard first != last else { return value }
                let parts = value.split(separator: "\n", omittingEmptySubsequences: false)
                let base = outline.rows[lines[first].row].depth
                var result = [String]()
                for (i, body) in parts.enumerated() {
                    if first + i == last && body.isEmpty {
                        result.append("")
                        continue
                    }
                    let row = lines[first + i]
                    let depth = outline.rows[row.row].depth
                    result.append(String(repeating: "\t", count: max(0, depth - base)) + body)
                    if row.controls.collapsed && first + i < last {
                        for child in outline.rows[branch(row.row).dropFirst()] {
                            result.append(String(repeating: "\t", count: max(0, child.depth - base)) + child.text)
                        }
                    }
                }
                return result.joined(separator: "\n")
            }.joined()
            guard !text.isEmpty else { return false }
        }
        let board = editingPasteboard
        board.clearContents()
        if let workspace { return workspace.copy(text, to: board, workspace: workspaceID) }
        return board.setString(text, forType: .string)
    }

    override func copy(_ sender: Any?) {
        finishComposition()
        _ = copySelection()
    }

    override func cut(_ sender: Any?) {
        finishComposition()
        guard isEditable else { return }
        if !isOutlineMode && !selectsWholeParagraphs && selectedParts.contains(where: protect) { return }
        if copySelection() { delete(sender) }
    }

    private func pasteRows(_ text: String) -> Bool {
        let at = lines[selectedLines.lowerBound].row
        guard outline.rows[at].id != focusID else { return false }
        let parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        do {
            guard let (tree, id) = try outline.editing(.pasteRows, at...at, parts.joined(separator: "\n")) else {
                return false
            }
            let depth = tree.rows[at].depth
            let last = tree.rows[at..<(at + parts.count)].last { $0.depth == depth }
            let selected = Selection(id, 0, through: last?.id, outline: true, reversed: false)
            replaceTree(tree, at: selected, name: "행 붙여넣기")
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.readSelection(from: board, type: type) }
        guard isEditable, let value = board.string(forType: type) else { return false }
        finishComposition()
        let text: String
        do { text = try workspace?.pasted(value, from: board, workspace: workspaceID) ?? value }
        catch { warn(error.localizedDescription); return false }
        if isOutlineMode { return pasteRows(text) }
        let parts = selectedParts
        editSelections(parts.isEmpty ? [selectedRange()] : parts, pasting: text)
        return true
    }

    override func paste(_ sender: Any?) {
        finishComposition()
        typingEnd = nil
        if editingPasteboard.availableType(from: [.string]) != nil {
            _ = readSelection(from: editingPasteboard, type: .string)
        } else if !isOutlineMode {
            super.paste(sender)
        }
        typingEnd = nil
    }

    // A paragraph can wrap, and the last one can own a second, empty row.
    func rows(in fragment: OutlineFragment) -> [RowLayout] {
        guard let manager = textLayoutManager, fragment.textElement != nil else { return [] }
        let parts = fragment.textLineFragments
        guard let first = parts.first, let last = parts.last else { return [] }
        let inset = textContainerOrigin
        let frame = fragment.layoutFragmentFrame
        let origin = CGPoint(x: frame.minX + inset.x, y: frame.minY + inset.y)
        let base = outline.rows[lines[0].row].depth
        let offset = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
        let index = displayLine(at: offset)
        func row(_ i: Int, _ a: NSTextLineFragment, _ b: NSTextLineFragment, extra: Bool = false) -> RowLayout {
            let row = lines[i].row
            let item = outline.rows[row]
            var start = a.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
            var end = b.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
            if extra {
                start.origin.x = inset.x + (textContainer?.lineFragmentPadding ?? 0) + indent(for: item.depth - base)
                end = start
            }
            return RowLayout(index: i, id: item.id, depth: item.depth - base,
                first: start, last: end, origin: origin, fragment: extra ? nil : fragment,
                controls: lines[i].controls)
        }
        guard parts.count > 1, last.characterRange.length == 0 else { return [row(index, first, last)] }
        let primary = row(index, first, parts[parts.count - 2])
        let tail = displayLine(at: textStorage?.length ?? offset)
        return tail > index ? [primary, row(tail, last, last, extra: true)] : [primary]
    }

    func visibleRows(padding: CGFloat = 0) -> [RowLayout] {
        guard let manager = textLayoutManager,
              let visible = manager.textViewportLayoutController.viewportRange else { return [] }
        var result: [RowLayout] = []
        var start = visible.location
        if padding > 0 {
            // Capture adjacent rows only if already laid out. Forcing layout above the
            // viewport can move the visible fragments away from their hit-test positions.
            let i = displayLine(at: manager.offset(from: manager.documentRange.location, to: start))
            if i > 0, let previous = manager.location(manager.documentRange.location, offsetBy: lines[i - 1].start) {
                start = previous
            }
        }
        let bottom = visibleRect.maxY + padding - textContainerOrigin.y
        manager.enumerateTextLayoutFragments(from: start, options: .ensuresExtraLineFragment) { fragment in
            guard fragment.layoutFragmentFrame.minY < bottom, let fragment = fragment as? OutlineFragment else { return false }
            result.append(contentsOf: self.rows(in: fragment))
            return true
        }
        return result
    }

    func drawControls(for rows: [RowLayout], at point: CGPoint) {
        guard let first = rows.first, let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: point.x - first.origin.x, y: point.y - first.origin.y)
        for row in rows { row.drawControls() }
    }

    override var shouldDrawInsertionPoint: Bool { !isOutlineMode && super.shouldDrawInsertionPoint }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if let hoveredRow, let grip = hoveredRow.gripRect, rect.intersects(grip) { hoveredRow.drawHover() }
        guard isOutlineMode, !restoringTree else { return }
        let groups = selectedLineGroups
        for row in visibleRows() where groups.contains(where: { $0.contains(row.index) }) {
            drawRowSelection(row, in: rect)
        }
    }

    private var textRight: CGFloat {
        bounds.width - textContainerOrigin.x - (textContainer?.lineFragmentPadding ?? 0)
    }

    func drawRowSelection(_ row: RowLayout, in rect: NSRect) {
        NSColor.systemGreen.withAlphaComponent(0.32).setFill()
        NSRect(x: row.first.minX, y: row.top, width: max(0, textRight - row.first.minX),
               height: row.bottom - row.top).intersection(rect).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if !isOutlineMode, focusID == nil, textStorage?.length == 0 && outline.rows.count == 1 {
            let hint = "새 줄은 Return, 들여쓰기는 Tab"
            hint.draw(at: NSPoint(x: textContainerOrigin.x + 34, y: textContainerOrigin.y),
                      withAttributes: [.font: rowFont, .foregroundColor: NSColor.placeholderTextColor])
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for row in visibleRows() {
            if let grip = row.gripRect { addCursorRect(grip, cursor: .pointingHand) }
            if let arrow = row.arrow { addCursorRect(arrow, cursor: .pointingHand) }
        }
        // A scroll or reflow can move handles under a stationary pointer.
        if let window, window.isKeyWindow {
            updateHover(at: window.mouseLocationOutsideOfEventStream)
        }
    }

    // NSTextView sets the I-beam both on entry and on subsequent moves within a cursor rect.
    @discardableResult
    private func updateHover(at location: NSPoint) -> Bool {
        let point = convert(location, from: nil)
        let position = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard rowDrag == nil, visibleRect.contains(point),
              let fragment = textLayoutManager?.textLayoutFragment(for: position) as? OutlineFragment else {
            hoveredRow = nil
            return false
        }
        let rows = rows(in: fragment)
        hoveredRow = rows.first { $0.grip(at: point) != nil }
        return hoveredRow != nil || rows.contains { $0.arrow?.contains(point) == true }
    }

    override func cursorUpdate(with event: NSEvent) {
        guard rowDrag == nil else { return }
        if updateHover(at: event.locationInWindow) { NSCursor.pointingHand.set() }
        else { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if updateHover(at: event.locationInWindow) { NSCursor.pointingHand.set() }
        else { super.mouseMoved(with: event) }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea !== hoverArea { return super.mouseEntered(with: event) }
        updateHover(at: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea !== hoverArea { return super.mouseExited(with: event) }
        hoveredRow = nil
    }

    private func attachment(at point: NSPoint) -> (Int, WorkspacePart)? {
        guard let workspace, let storage = textStorage, let window else { return nil }
        let index = characterIndexForInsertion(at: point)
        let screen = window.convertPoint(toScreen: convert(point, to: nil))
        for i in [index, index - 1] {
            guard let part = workspace.part(in: storage, at: i) else { continue }
            let frame = firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
            if frame.contains(screen) { return (i, part) }
        }
        return nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let (index, _) = attachment(at: convert(event.locationInWindow, from: nil)) else {
            return super.menu(for: event)
        }
        finishComposition()
        let menu = NSMenu()
        for (title, action) in [("첨부 열기", #selector(openPart(_:))), ("표시 설정…", #selector(editPart(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        return menu
    }

    @objc private func openPart(_ sender: NSMenuItem) {
        guard let storage = textStorage, let part = workspace?.part(in: storage, at: sender.tag) else { return }
        onOpenPart?(part)
    }

    @objc private func editPart(_ sender: NSMenuItem) {
        guard isEditable, let storage = textStorage, let part = workspace?.part(in: storage, at: sender.tag),
              let replacement = part.editDisplay() else { return }
        isOutlineMode = false
        setSelectedRange(NSRange(location: sender.tag, length: 1))
        do { try insertPart(replacement) } catch { presentError(error) }
    }

    override func mouseDown(with event: NSEvent) {
        hoveredRow = nil
        rowDrag = nil
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let (_, part) = attachment(at: point) {
            finishComposition()
            onOpenPart?(part)
            return
        }
        for row in visibleRows() {
            let arrow = row.arrow?.contains(point) == true
            let grip = row.grip(at: point)
            guard arrow || grip != nil else { continue }
            finishComposition()
            guard let index = lines.firstIndex(where: { outline.rows[$0.row].id == row.id }) else { return }
            if arrow {
                if row.focused { focusOutRow(nil) } else { focus(on: lines[index].row) }
            } else if let grip {
                stopMotion()
                rowDrag = RowDrag(line: index, rows: branch(lines[index].row), grip: grip, origin: event.locationInWindow)
            }
            return
        }
        if let pending, pending.line.row != pending.lastRow { finishComposition() }
        isOutlineMode = false
        stopMotion()
        super.mouseDown(with: event)
    }

    // At a depth change the two halves facing the same gap can have different parents.
    private func dropTarget(_ drag: RowDrag, at point: CGPoint) -> RowDrag.Drop? {
        // Control requests a link in Bike. Never turn that gesture into a move.
        guard isEditable, !drag.modifiers.contains(.control), visibleRect.contains(point),
              !lines[drag.line].controls.focused else { return nil }
        let visible = visibleRows()
        guard let row = visible.first(where: { point.y < $0.bottom }) ?? visible.last else { return nil }
        let target = lines[row.index].row
        guard !drag.rows.contains(target) else { return nil }
        let above = point.y < (row.top + row.bottom) / 2
        let child = !above && row.parent && !row.collapsed
        guard !row.focused || child else { return nil }
        let depth = child ? row.depth + 1 : row.depth
        let base = outline.rows[lines[0].row].depth
        if !drag.copy && base + depth == outline.rows[drag.rows.lowerBound].depth {
            if above ? target == drag.rows.upperBound : row.index + 1 == drag.line { return nil }
        }
        let x = row.first.minX - 3 + indent(for: depth) - indent(for: row.depth)
        return RowDrag.Drop(target: target, placement: above ? .before : child ? .firstChild : .after,
                            marker: CGPoint(x: x, y: above ? row.top : row.bottom))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag = rowDrag else { return super.mouseDragged(with: event) }
        guard drag.track(event.locationInWindow) else { return }
        drag.modifiers = event.modifierFlags
        updateRowDrag()
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        rowDrag?.modifiers = event.modifierFlags
        updateRowDrag()
    }

    private func updateRowDrag() {
        guard let drag = rowDrag, let pointer = drag.pointer else { return }
        let point = convert(pointer, from: nil)
        let drop = dropTarget(drag, at: point)
        drag.show(drop, in: layer, right: textRight)

        // Keep scrolling while the pointer rests at an edge, even without new mouse events.
        let viewport = visibleRect
        guard !drag.scrolling, isEditable, !lines[drag.line].controls.focused,
              enclosingScrollView != nil, viewport.contains(point) else { return }
        let edge: CGFloat = 24
        let delta = max(0, point.y - viewport.maxY + edge) - max(0, viewport.minY + edge - point.y)
        guard (delta < 0 && viewport.minY > bounds.minY) || (delta > 0 && viewport.maxY < bounds.maxY) else { return }
        drag.scrolling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self, weak drag] in
            guard let self, let drag, self.rowDrag === drag else { return }
            drag.scrolling = false
            if drag.pointer == pointer {
                var origin = self.visibleRect.origin
                origin.y += delta / 2
                self.scroll(origin)
            }
            self.updateRowDrag()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag = rowDrag else { return super.mouseUp(with: event) }
        rowDrag = nil
        defer { updateHover(at: event.locationInWindow) }
        guard drag.track(event.locationInWindow) else {
            let line = lines[drag.line]
            switch drag.grip {
            case .bullet: focus(on: line.row)
            case .disclosure: fold(!line.controls.collapsed, at: drag.line)
            }
            return
        }
        drag.modifiers = event.modifierFlags
        guard let drop = dropTarget(drag, at: convert(event.locationInWindow, from: nil)) else { return }
        do {
            guard let (tree, id) = try outline.placingBranch(at: drag.rows.lowerBound, drop.placement,
                                                            target: drop.target, copy: drag.copy) else { return }
            if drag.copy, !folded.isEmpty, let first = tree.rows.firstIndex(where: { $0.id == id }) {
                for (source, clone) in zip(outline.rows[drag.rows], tree.rows[first...]) where folded.contains(source.id) {
                    folded.insert(clone.id)
                }
            }
            replaceTree(tree, at: selection(), name: drag.copy ? "가지 복제" : "가지 이동", motion: .drop(id))
        } catch {
            presentError(error)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        keepCaretOnLiveResize = false
        stopMotion()
        super.scrollWheel(with: event)
        updateRowDrag()
    }

    override func viewWillStartLiveResize() {
        stopMotion()
        keepCaretOnLiveResize = caretVisible(inHeight: visibleRect.height)
        super.viewWillStartLiveResize()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        // TextKit may replace its estimated paragraph heights once more after the drag.
        if keepCaretOnLiveResize { revealCaretAfterResize() }
        keepCaretOnLiveResize = false
    }
}
