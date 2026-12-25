import AppKit

extension OutlineEditor {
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
}
