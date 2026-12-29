import AppKit

extension OutlineEditor {
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let window, window.isKeyWindow else { return }
        // Scrolling can change the control under the pointer without entering a new tracking area.
        let location = window.mouseLocationOutsideOfEventStream
        let cursor = updateHover(at: location) ?? NSCursor.iBeam
        guard rowDrag == nil, cursor !== NSCursor.current, visibleRect.contains(convert(location, from: nil)),
              let root = window.contentView, let parent = root.superview,
              root.hitTest(parent.convert(location, from: nil)) === self else { return }
        cursor.set()
    }

    // The header is above the code fragment, in the previous paragraph's gap or the top inset.
    private func hitsCodeButton(at point: NSPoint, position: NSPoint) -> Bool {
        guard outline.rows.hasCode, let manager = textLayoutManager else { return false }
        // The header is taller than one code line. Probe each half into that first line.
        let height = RowLayout.codeHeaderHeight
        for offset in [height / 2, height] {
            let probe = NSPoint(x: position.x, y: position.y + offset)
            guard let fragment = manager.textLayoutFragment(for: probe) as? OutlineFragment else { continue }
            for row in rows(in: fragment) where row.controls.style == .code {
                guard row.top <= point.y, point.y < row.first.minY else { continue }
                if row.codeCopyButton?.contains(point) == true { return true }
                if isEditable, row.languageButton?.contains(point) == true { return true }
            }
        }
        return false
    }

    // Use the editor's single tracking area for both entry and movement between controls.
    @discardableResult
    private func updateHover(at location: NSPoint) -> NSCursor? {
        let point = convert(location, from: nil)
        if imageResize != nil {
            setHoveredRow(nil)
            return .resizeLeftRight
        }
        let inside = rowDrag == nil && visibleRect.contains(point) && rowMotion?.blocksFocusClick != true
        if inside, let hit = rowMotion?.completionHit(at: point) {
            setHoveredRow(nil)
            updateImageControls()
            if case .task = hit, isEditable { return .pointingHand }
            return .arrow
        }
        let hit = inside ? attachment(at: point) : nil
        updateImageControls(hover: hit, pointer: point)
        guard inside else {
            setHoveredRow(nil)
            return nil
        }
        if imageControls?.grip.contains(point) == true {
            setHoveredRow(nil)
            return .resizeLeftRight
        }
        if hit?.1.type == .image || imageControls?.toolbar.contains(point) == true {
            setHoveredRow(nil)
            return .pointingHand
        }
        let position = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        if hitsCodeButton(at: point, position: position) {
            setHoveredRow(nil)
            return .pointingHand
        }
        guard let fragment = textLayoutManager?.textLayoutFragment(for: position) as? OutlineFragment else {
            setHoveredRow(nil)
            return webLinkButton(at: point) != nil ? .pointingHand : nil
        }
        let rows = rows(in: fragment)
        // A focused row with all children hidden still has a ring but no clickable grip.
        let bullet = rows.first { $0.controls.hasHiddenCompletedChildren && $0.hoverCircle.contains(point) }
        setHoveredRow(rows.first { $0.grip(at: point) != nil }, completionBullet: bullet)
        if webLinkButton(at: point, in: fragment) != nil { return .pointingHand }
        if NSEvent.modifierFlags.contains(.command), webLink(at: point) != nil { return .pointingHand }
        if let (_, part) = hit, workspace?.pageTitle(for: part) != nil { return .pointingHand }
        let isTask = isEditable && rows.contains { $0.taskButton?.contains(point) == true }
        return hoveredRow != nil || isTask ? .pointingHand : nil
    }

    override func cursorUpdate(with event: NSEvent) {
        guard rowDrag == nil else { return }
        if let cursor = updateHover(at: event.locationInWindow) { cursor.set() }
        else { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let cursor = updateHover(at: event.locationInWindow) { cursor.set() }
        else { super.mouseMoved(with: event) }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea !== hoverArea { return super.mouseEntered(with: event) }
        updateHover(at: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea !== hoverArea { return super.mouseExited(with: event) }
        setHoveredRow(nil)
        updateImageControls()
    }

    func attachment(at point: NSPoint) -> (Int, WorkspacePart)? {
        guard let workspace, workspace.hasAttachments, let storage = textStorage else { return nil }
        let index = characterIndexForInsertion(at: point)
        for i in [index, index - 1] {
            guard let part = workspace.part(in: storage, at: i),
                  attachmentFrame(at: i)?.contains(point) == true else { continue }
            return (i, part)
        }
        return nil
    }

    func attachmentFrame(at index: Int) -> NSRect? {
        guard let manager = textLayoutManager, let storage = textStorage,
              (0..<storage.length).contains(index), storage.mutableString.character(at: index) == 0xfffc,
              let location = manager.location(manager.documentRange.location, offsetBy: index),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        // The selection rectangle can be as tall as a neighboring image.
        let origin = fragment.layoutFragmentFrame.origin
        return fragment.frameForTextAttachment(at: location)
            .offsetBy(dx: origin.x + textContainerOrigin.x, dy: origin.y + textContainerOrigin.y)
    }

    // TextKit already hit-tests the destination while the branch is still moving.
    private func finishMovingRows(at event: NSEvent) -> RowMotion.CompletionHit? {
        let point = convert(event.locationInWindow, from: nil)
        guard let motion = rowMotion else { return nil }
        let hit = motion.blocksFocusClick ? .consume : motion.completionHit(at: point)
        guard let hit else { return nil }
        stopMotion()
        return hit
    }

    override func rightMouseDown(with event: NSEvent) {
        guard finishMovingRows(at: event) == nil else { return }
        super.rightMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard finishMovingRows(at: event) == nil else { return nil }
        activateClickedPane()
        let point = convert(event.locationInWindow, from: nil)
        guard let (hit, part) = attachment(at: point) else {
            let links = webLinkMenuItems(at: point)
            let menu = super.menu(for: event) ?? NSMenu()
            menu.font = .r6Font(ofSize: menu.font.pointSize)
            if let controller = window?.windowController as? WorkspaceWindow, controller.commentUI.anchor != nil {
                menu.insertItem(.separator(), at: 0)
                let command = WorkspaceMenuCommand.addComment
                let item = command.command.current.menuItem(action: command.action)
                item.target = controller
                menu.insertItem(item, at: 0)
            }
            for link in links.reversed() { menu.insertItem(link, at: 0) }
            return menu
        }
        guard let index = finishComposition(mapping: NSRange(location: hit, length: 1))?.location,
              let storage = textStorage, workspace?.part(in: storage, at: index) == part else { return nil }
        if part.type == .image { return imageMenu(at: index, part: part) }
        let menu = NSMenu.r6Menu()
        let page = workspace?.pageTitle(for: part) != nil
        var actions = [(page ? "페이지 열기" : "첨부 열기", #selector(openPart(_:)))]
        if isEditable && !page { actions.append(("표시 설정…", #selector(editPart(_:)))) }
        for (title, action) in actions {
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
              workspace?.pageTitle(for: part) == nil else { return }
        AttachmentDisplayEditor(part: part).present(in: self, at: sender.tag)
    }

    override func becomeFirstResponder() -> Bool {
        guard !completionScopeIsEmpty, super.becomeFirstResponder() else { return false }
        onPaneActivate?()
        selectionTools?.schedule()
        imageSelectionChanged()
        return true
    }

    func activateClickedPane() {
        // Checkboxes and row grips can act before NSTextView requests first responder.
        guard let onPaneActivate else { return }
        onPaneActivate()
        if let window, window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func mouseDown(with event: NSEvent) {
        let moving = finishMovingRows(at: event)
        consumedFocusPress = moving != nil
        if case .consume = moving { return }
        pendingReplacement = nil
        cancelImageResize()
        activateClickedPane()
        onFindInteraction?()
        presence?.interact()
        setHoveredRow(nil)
        rowDrag = nil
        if case .task(let id) = moving {
            finishComposition()
            if isEditable, let index = outline.rows.index(ofID: id), lines.index(ofRow: index) != nil {
                toggleTask(at: index)
            }
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let singleClick = event.clickCount == 1 && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if singleClick || event.modifierFlags.contains(.command), let href = webLinkButton(at: point)?.href,
           InlineStyle(href: href).isValid, let url = URL(string: href) {
            NSWorkspace.shared.open(url)
            return
        }
        if event.modifierFlags.contains(.command), let url = webLink(at: point) {
            NSWorkspace.shared.open(url)
            return
        }
        if event.clickCount == 2 || singleClick, let (index, part) = attachment(at: point) {
            if part.type == .image {
                clickImage(at: index, part: part, event: event)
                return
            }
            if event.clickCount == 2 || workspace?.pageTitle(for: part) != nil {
                finishComposition()
                onOpenPart?(part)
                return
            }
        }
        if imageControls != nil { imageControls = nil }
        for row in visibleRows() {
            if isEditable, let button = row.languageButton, button.contains(point) {
                finishComposition()
                languageMenu(for: row.id)?.popUp(positioning: nil, at: NSPoint(x: button.minX, y: button.maxY), in: self)
                return
            }
            if row.codeCopyButton?.contains(point) == true {
                finishComposition()
                copyCode(id: row.id)
                return
            }
            if isEditable, row.taskButton?.contains(point) == true {
                finishComposition()
                if let index = outline.rows.index(ofID: row.id) { toggleTask(at: index) }
                return
            }
            guard let grip = row.grip(at: point) else { continue }
            finishComposition()
            guard let index = visibleIndex(ofID: row.id) else { return }
            stopMotion()
            cancelCaretClick()
            rowDrag = RowDrag(line: index, rows: branch(lines[index].row), grip: grip, origin: event.locationInWindow)
            return
        }
        let placeCaret = singleClick && !isOutlineMode && !hasMarkedText() && composition.pending == nil
        if let pending = composition.pending, pending.line.row != pending.lastRow { finishComposition() }
        isOutlineMode = false
        stopMotion()
        placingCaretByClick = placeCaret
        selectionTools?.trackingSelection = true
        super.mouseDown(with: event)
        selectionTools?.trackingSelection = false
        selectionTools?.schedule()
        finishCaretClick()
        // Let TextKit finish a drag or word selection before interpreting a click.
        if singleClick, selectedRanges.count == 1, selectedRange().length == 0 {
            if let onOpenComment, let thread = commentHighlights.thread(at: point, in: self) {
                onOpenComment(thread)
            } else {
                openAgentTag(at: point)
            }
        }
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
        let x = row.contentLeft - 3 + indent(for: depth) - indent(for: row.depth)
        return RowDrag.Drop(target: target, placement: above ? .before : child ? .firstChild : .after,
                            marker: CGPoint(x: x, y: above ? row.top : row.bottom))
    }

    override func mouseDragged(with event: NSEvent) {
        guard !consumedFocusPress else { return }
        if imageResize != nil {
            dragImage(to: event.locationInWindow.x)
            return
        }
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

    func updateRowDrag() {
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
                let origin = self.visibleRect.origin
                self.scroll(NSPoint(x: origin.x, y: origin.y + delta / 2))
                (self.enclosingScrollView as? AppScrollView)?.revealScrollbars(from: origin)
            }
            self.updateRowDrag()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if consumedFocusPress {
            consumedFocusPress = false
            return
        }
        if imageResize != nil {
            finishImageResize(at: event.locationInWindow.x)
            updateHover(at: event.locationInWindow)
            return
        }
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
            if drag.copy, !visibility.folded.isEmpty, let first = tree.rows.index(ofID: id) {
                for (source, clone) in zip(outline.rows[drag.rows], tree.rows[first...]) {
                    visibility.copyFold(from: source.id, to: clone.id)
                }
            }
            replaceTree(tree, at: selection(), name: drag.copy ? "가지 복제" : "가지 이동", motion: .drop(id))
        } catch {
            presentError(error)
        }
    }
}
