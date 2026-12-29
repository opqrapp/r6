import AppKit

extension OutlineEditor {
    static let horizontalInset: CGFloat = 20
    static let workspaceVerticalInset: CGFloat = 6

    override func viewDidMoveToWindow() {
        clearImageControls()
        cancelImagePaste()
        dismissInputCommands()
        setHoveredRow(nil)
        rowDrag = nil
        stopMotion()
        super.viewDidMoveToWindow()
        guard documentSession == nil, let manager = window?.undoManager else { return }
        manager.groupsByEvent = false
        manager.levelsOfUndo = 100
    }

    // Clip before loading so TextKit lays out the viewport instead of the whole document.
    func makeScrollView() -> NSScrollView {
        let scroll = AppScrollView(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = self
        NotificationCenter.default.addObserver(self, selector: #selector(updatePaper),
                                               name: AppSettings.changed, object: nil)
        updatePaper()
        return scroll
    }

    @objc private func updatePaper() {
        // The night writing surface keeps its green tint even when macOS is already dark.
        let paper = AppSettings.nightTheme
            ? NSColor(srgbRed: 25 / 255, green: 33 / 255, blue: 29 / 255, alpha: 1)
            : NSColor.padoPaper
        backgroundColor = paper
        enclosingScrollView?.backgroundColor = paper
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
            let caret = self.webLinkCaret(local, at: range.location)
            result = window.convertToScreen(self.convert(caret, to: nil))
            return false
        }
        return result
    }

    private var resizeCaret: NSRect? {
        if let indicator = subviews.first(where: { $0 is NSTextInsertionIndicator && !$0.isHidden }) {
            return indicator.frame
        }
        // AppKit can hide the indicator before delivering the resize to the text view.
        guard window?.firstResponder === self, canFollow, !isOutlineMode, selectedRange().length == 0 else { return nil }
        return presenceCaret(at: selectedRange().location)
    }

    // Preserve a visible caret without pulling the user back after scrolling away.
    private func caretVisible(inHeight height: CGFloat) -> Bool {
        guard !restoringTree, window != nil, let caret = resizeCaret else { return false }
        let top = visibleRect.minY
        return top <= caret.midY && caret.midY <= top + height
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

        // On a blank row TextKit can accept a partially clipped insertion point.
        // Only follow a caret that was visible before this resize.
        let clip = visibleRect
        guard selectedRange().length == 0, let caret = resizeCaret, caret.height <= clip.height,
              caret.minY < clip.maxY, caret.maxY > clip.minY else { return }
        if caret.maxY > clip.maxY {
            scroll(NSPoint(x: clip.minX, y: caret.maxY - clip.height))
        } else if caret.minY < clip.minY {
            scroll(NSPoint(x: clip.minX, y: caret.minY))
        }
    }

    // The first scrollbar can narrow the viewport after a row link has already centered the caret.
    private func centeredCaret(beforeResizeFrom oldSize: NSSize) -> Int? {
        guard !inLiveResize, oldSize.width > visibleRect.width, oldSize.height == visibleRect.height,
              oldSize.width == enclosingScrollView?.bounds.width, canFollow, !isOutlineMode else { return nil }
        let range = selectedRange()
        guard range.length == 0, let caret = presenceCaret(at: range.location),
              abs(caret.midY - visibleRect.midY) <= 1 else { return nil }
        return range.location
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        let keepCaret = oldSize != visibleRect.size && caretVisible(inHeight: oldSize.height)
        let centered = centeredCaret(beforeResizeFrom: oldSize)
        super.resize(withOldSuperviewSize: oldSize)
        if !restoringTree, composition.depth == 0, styledWidth != bounds.width { refreshIndents() }
        if let clip = enclosingScrollView?.contentView, oldSize.height != clip.bounds.height { needsLayout = true }
        if keepCaret { revealCaretAfterResize() }
        if let centered {
            textLayoutManager?.textViewportLayoutController.layoutViewport()
            centerPresence(at: centered)
        }
    }

    override func layout() {
        if !restoringTree, composition.depth == 0, styledWidth != bounds.width {
            refreshIndents()
        }
        let previous = bounds.size
        super.layout()
        guard !restoringTree else { return }
        // A long document can reach its last paragraph for the first time while scrolling.
        if composition.depth == 0, composition.pending == nil, lines.last?.start == textStorage?.length {
            repairTrailingBlank()
        }
        updateScrollHeight()
        // When the first scrollbar appears, the nested resize sees the caret before rewrapping.
        if bounds.width < previous.width, previous.height <= visibleRect.height,
           findRanges.isEmpty || window?.firstResponder === self {
            scrollRangeToVisible(selectedRange())
            refreshViewportAndCaret()
        } else if bounds.height != previous.height, composition.depth == 0, composition.pending == nil,
                  selectedRange().location == textStorage?.length,
                  subviews.contains(where: { $0 is NSTextInsertionIndicator && $0.isHidden }) {
            // Measuring the last paragraph after a jump can hide the caret at its estimated position.
            updateInsertionPointStateAndRestartTimer(false)
        }
    }

    // The extra line can overlap the preceding paragraph or lose its spacing after an indent.
    func repairTrailingBlank() {
        // The viewport and document height can lag by one edit. Include a partially
        // visible last line even when the estimated bottom still lies below the clip.
        guard let storage = textStorage, storage.mutableString.hasSuffix("\n"),
              let manager = textLayoutManager,
              let newline = manager.location(manager.documentRange.endLocation, offsetBy: -1),
              manager.textViewportLayoutController.viewportRange?.contains(newline) == true ||
                visibleRect.maxY >= textBottom - paragraphFonts.bodyRowHeight else { return }
        let range = NSTextRange(location: newline)
        manager.ensureLayout(for: range)
        guard let parts = manager.textLayoutFragment(for: newline)?.textLineFragments,
              let extra = parts.last, extra.characterRange.length == 0,
              let previous = parts.dropLast().last,
              let style = storage.attribute(.paragraphStyle, at: storage.length.advanced(by: -1),
                                            effectiveRange: nil) as? NSParagraphStyle else { return }
        // The preceding line can be a tall heading or a code block with its own gap.
        let gap = extra.typographicBounds.minY - previous.typographicBounds.maxY
        // After a font change the empty row can inherit the code block's fixed height
        // even though the paragraph gap is already correct.
        let afterCode = lines.count > 1 && lines[lines.count - 2].controls.style == .code
        let expectedHeight = paragraphFonts.minimumLineHeight(for: lines[lines.count - 1].controls.style)
        let wrongHeight = afterCode && abs(extra.typographicBounds.height - expectedHeight) > 0.5
        guard gap < style.paragraphSpacing - 0.5 || wrongHeight else { return }

        // Only follow a caret that was fully visible before the paragraph gap was restored.
        let visible = visibleRect
        let caret = subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden &&
            $0.frame.minY >= visible.minY && $0.frame.maxY <= visible.maxY }

        // Measure with the final paragraph's typing style without changing NSTextView's selection.
        let current = manager.textSelections
        let tail = NSTextSelection(manager.documentRange.endLocation, affinity: .downstream)
        tail.typingAttributes = trailingBlankAttributes(spacingBefore: style.paragraphSpacing)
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

    // Leave scrollWheel to AppKit so the editor remains eligible for responsive scrolling.
    func observeLiveScroll() {
        let center = NotificationCenter.default
        let scroll = enclosingScrollView
        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification] {
            center.removeObserver(self, name: name, object: nil)
            if let scroll {
                center.addObserver(self, selector: #selector(userScrolled(_:)), name: name, object: scroll)
            }
        }
    }

    @objc private func userScrolled(_ notification: Notification) {
        // A conventional mouse wheel can send didLiveScroll without a start notification.
        cancelImageResize()
        presence?.interact()
        keepCaretOnLiveResize = false
        stopMotion()
        if notification.name == NSScrollView.didLiveScrollNotification { updateRowDrag() }
    }

    override func viewWillStartLiveResize() {
        cancelImageResize()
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

    func zoomReturnPoint(at row: Int, depth: Int) -> FocusPath.ReturnPoint? {
        guard let line = lines.index(ofRow: row) else { return nil }
        let start = lines[line].start
        var point = FocusPath.ReturnPoint(depth: depth)
        let range = selectedRange()
        // A bullet click may start with a selection on an unrelated row.
        if !isOutlineMode, selectedRanges.count == 1, range.length == 0,
           self.line(at: range.location) == line, range.location > start {
            point.column = start.distance(to: range.location)
            point.text = outline.rows[row].text
            point.upstream = selectionAffinity == .upstream
        }
        let position = start.advanced(by: point.column)
        if enclosingScrollView != nil,
           let rect = presenceCaret(at: position, affinity: point.upstream ? .upstream : .downstream),
           visibleRect.intersects(rect) {
            point.offset = rect.midY - visibleRect.minY
        }
        return point
    }

    func restoreZoomOffset(_ offset: CGFloat) {
        // Re-measure after revealing paragraphs whose heights TextKit had estimated.
        for pass in 0..<2 {
            guard let rect = presenceCaret(at: selectedRange().location, affinity: selectionAffinity) else { return }
            // The caret beside an image can be taller than the viewport.
            let first = rect.height / 2, last = visibleRect.height - first
            let target = min(max(min(first, last), offset), max(first, last))
            let y = max(0, rect.midY - target)
            guard abs(visibleRect.minY - y) > 0.5 else { return }
            scroll(NSPoint(x: visibleRect.minX, y: y))
            if pass == 0 { textLayoutManager?.textViewportLayoutController.layoutViewport() }
        }
    }

    func finishLayout(scrollToCaret: Bool) {
        // After a deletion TextKit can loop estimating a wrapped paragraph from a stale viewport.
        if let manager = textLayoutManager,
           let previousEnd = manager.textViewportLayoutController.viewportRange?.endLocation,
           previousEnd.compare(manager.documentRange.endLocation) == .orderedDescending {
            manager.ensureLayout(for: NSTextRange(location: manager.documentRange.endLocation))
        }
        if documentSession != nil {
            // The first row has no preceding paragraph to reserve its code toolbar.
            let toolbar = lines[0].controls.style == .code ? RowLayout.codeHeaderHeight : 0
            let inset = Self.workspaceVerticalInset + toolbar
            if textContainerInset.height != inset { textContainerInset.height = inset }
        }
        layoutSubtreeIfNeeded()
        repairTrailingBlank()
        updateScrollHeight()
        // A scrollbar can narrow the text and wrap it again after the indents change.
        if styledWidth != bounds.width {
            refreshIndents()
            layoutSubtreeIfNeeded()
            repairTrailingBlank()
            updateScrollHeight()
        }
        // Dropping far from the caret should leave the viewport at the destination.
        if scrollToCaret { scrollRangeToVisible(selectedRange()) }
        if let manager = textLayoutManager,
           let end = manager.textViewportLayoutController.viewportRange?.endLocation {
            switch end.compare(manager.documentRange.endLocation) {
            case .orderedDescending:
                // Removing the final line break can leave a stale fragment above the caret.
                refreshViewportAndCaret()
            case .orderedAscending:
                // A single-character undo can leave the viewport short of a visible row.
                if let next = manager.textLayoutFragment(for: end),
                   next.layoutFragmentFrame.minY + textContainerOrigin.y < visibleRect.maxY {
                    refreshViewportAndCaret()
                }
            case .orderedSame: break
            }
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
}
