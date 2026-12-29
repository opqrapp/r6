import Foundation

@MainActor
final class Outline {
    private(set) var rows: OutlineRows
    // The highest allocated ID may have been deleted. Keep the allocator with its version.
    private var nextID: UInt64
    private weak var origin: Outline?
    private var originRevision: UInt64 = 0
    private var revision: UInt64 = 0
    private var unchangedEnds: (prefix: Int, suffix: Int)?
    private var replacedText: IndexSet?

    init(data: Data? = nil) throws {
        (rows, nextID) = try OutlineFileFormatting.decode(data)
    }

    init(preorder: [Row]) throws {
        guard !preorder.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var limit = 0
        for (index, row) in preorder.enumerated() {
            guard row.id == UInt64(index + 1), (0...limit).contains(row.depth), row.hasValidRuns,
                  try OutlineBuffer.validate(text: row.text, style: row.style, language: row.language)
            else { throw CocoaError(.fileReadCorruptFile) }
            limit = row.depth + 1
        }
        rows = OutlineRows(preorder)
        nextID = UInt64(preorder.count) + 1
    }

    private init(sharing previous: Outline) {
        rows = previous.rows
        nextID = previous.nextID
        origin = previous
        originRevision = previous.revision
    }

    // Only a direct edit or its undo has known bounds. The original may have been typed into since.
    func change(from previous: Outline) -> (before: Range<Int>, after: Range<Int>, content: IndexSet?)? {
        let edited: Outline
        if origin === previous, originRevision == previous.revision {
            edited = self
        } else if previous.origin === self, previous.originRevision == revision {
            edited = previous
        } else {
            return nil
        }
        guard let (prefix, suffix) = edited.unchangedEnds else {
            assert(rows.count == previous.rows.count)
            return (0..<0, 0..<0, nil)
        }
        assert(prefix + suffix <= min(previous.rows.count, rows.count))
        return (prefix..<(previous.rows.count - suffix), prefix..<(rows.count - suffix), edited.replacedText)
    }

    private func willChange(_ range: Range<Int>) {
        let (prefix, suffix) = unchangedEnds ?? (rows.count, rows.count)
        unchangedEnds = (min(prefix, range.lowerBound), min(suffix, rows.count - range.upperBound))
        revision += 1
        replacedText = nil
    }

    private func replace(_ range: Range<Int>, with current: [Row]) {
        willChange(range)
        rows.replaceSubrange(range, with: current)
    }

    private func rotate(_ first: Int, _ middle: Int, _ last: Int) {
        willChange(first..<last)
        rows.rotate(first, middle, last)
    }

    // Both endpoints use the original coordinates. Unaffected siblings stay in the rope.
    private func move(_ source: Range<Int>, to destination: Int, inserting branch: [Row]) {
        assert(destination <= source.lowerBound || destination >= source.upperBound)
        if destination == source.lowerBound || destination == source.upperBound {
            replace(source, with: branch)
            return
        }
        let index = destination > source.lowerBound ? destination - source.count : destination
        replace(source, with: [])
        replace(index..<index, with: branch)
    }

    // The scratch tree owns only the affected rows and their boundary context.
    // Publish a new root only after the entire Blood command has succeeded.
    private func perform(_ op: Edit, _ range: ClosedRange<Int>, _ text: String,
                         replacing selections: [NSRange], suffix: String) throws -> UInt64 {
        let window = rows.window(op, range, text)
        let before = rows.materialize(window)
        let buffer = try OutlineBuffer(before, nextID: nextID)
        let local = (range.lowerBound - window.lowerBound)...(range.upperBound - window.lowerBound)
        let focus = try buffer.apply(op, local, text)
        guard focus != 0 else { return 0 }
        var after = try buffer.rows()
        if !suffix.isEmpty {
            guard op == .paste, let target = after.firstIndex(where: { $0.id == focus }) else {
                throw CocoaError(.coderInvalidValue)
            }
            after[target].text += suffix
            let row = after[target]
            guard try OutlineBuffer.validate(text: row.text, style: row.style, language: row.language) else {
                throw CocoaError(.fileWriteInapplicableStringEncoding)
            }
        }
        Row.restoreRuns(from: before, into: &after, editing: local, op: op, replacing: selections)
        let allocator = try buffer.nextID()
        guard allocator >= nextID else { throw CocoaError(.coderInvalidValue) }
        func same(_ a: Row, _ b: Row) -> Bool {
            a.id == b.id && a.depth == b.depth && a.style == b.style && a.language == b.language && a.runs == b.runs
                && a.text.utf8.elementsEqual(b.text.utf8)
        }
        nextID = allocator
        if op == .outdent {
            let destination = rows.boundary(from: window.upperBound, depth: before[0].depth - 1)
            move(window, to: destination, inserting: after)
            return focus
        }
        if op == .split, after[0].id == before[0].id {
            // Splitting a folded parent puts the new sibling after its descendants.
            assert(before.count == 1 && after.count == 2)
            let destination = rows.boundary(from: window.upperBound, depth: before[0].depth)
            replace(destination..<destination, with: [after[1]])
            if !same(before[0], after[0]) { replace(window, with: [after[0]]) }
            return focus
        }
        let limit = min(before.count, after.count)
        var first = 0, suffix = 0
        while first < limit && same(before[first], after[first]) { first += 1 }
        while suffix < limit - first && same(before[before.count - 1 - suffix], after[after.count - 1 - suffix]) {
            suffix += 1
        }
        if first + suffix < max(before.count, after.count) {
            let range = (window.lowerBound + first)..<(window.upperBound - suffix)
            replace(range, with: Array(after[first..<(after.count - suffix)]))
        }
        return focus
    }

    private func apply(_ op: Edit, _ range: ClosedRange<Int>, _ text: String,
                       replacing selections: [NSRange] = [], suffix: String = "") throws -> UInt64 {
        guard range.lowerBound >= 0, range.upperBound < rows.count else { return 0 }
        if op == .up || op == .down {
            guard let (first, middle, last) = rows.siblingSwap(op, range) else { return 0 }
            let focus = rows[range.lowerBound].id
            rotate(first, middle, last)
            return focus
        }
        if op == .replace, range.count == 1, !text.utf8.contains(10) {
            let index = range.lowerBound
            var row = rows[index]
            // A disjoint paste can shift a surviving link even when the text is identical.
            let sameText = row.text.utf8.elementsEqual(text.utf8)
            guard !sameText || selections.count > 1,
                  try OutlineBuffer.validate(text: text, style: row.style, language: row.language) else { return 0 }
            let runs = row.remappedRuns(to: text, replacing: selections)
            guard !sameText || runs != row.runs else { return 0 }
            row.runs = runs
            row.text = text
            replace(index..<(index + 1), with: [row])
            return row.id
        }
        return try perform(op, range, text, replacing: selections, suffix: suffix)
    }

    func setText(_ text: String, at index: Int, replacing range: NSRange? = nil) throws {
        guard rows.indices.contains(index) else { throw CocoaError(.coderInvalidValue) }
        guard !rows[index].text.utf8.elementsEqual(text.utf8) else { return }
        guard !text.utf8.contains(10),
              try apply(.replace, index...index, text, replacing: range.map { [$0] } ?? []) != 0 else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
    }

    func setRuns(_ runs: [InlineRun], at index: Int) throws {
        guard rows.indices.contains(index) else { throw CocoaError(.coderInvalidValue) }
        var row = rows[index]
        guard row.runs != runs else { return }
        row.runs = runs
        guard row.hasValidRuns else { throw CocoaError(.coderInvalidValue) }
        replace(index..<rows.index(after: index), with: [row])
    }

    func setStyle(_ style: RowStyle, at index: Int) throws {
        guard rows.indices.contains(index) else { throw CocoaError(.coderInvalidValue) }
        var row = rows[index]
        guard row.style != style else { return }
        row.style = style
        if style != .code { row.language = nil }
        guard try OutlineBuffer.validate(text: row.text, style: style, language: row.language) else {
            throw CocoaError(.coderInvalidValue)
        }
        replace(index..<(index + 1), with: [row])
    }

    func setLanguage(_ language: String?, at index: Int) throws {
        guard rows.indices.contains(index), rows[index].style == .code,
              language?.isCodeLanguageID != false else { throw CocoaError(.coderInvalidValue) }
        var row = rows[index]
        guard row.language != language else { return }
        row.language = language
        replace(index..<(index + 1), with: [row])
    }

    func copying() throws -> Outline { Outline(sharing: self) }

    func editing(_ op: Edit, _ range: ClosedRange<Int>, _ text: String = "",
                 replacing selection: NSRange? = nil) throws -> (Outline, UInt64)? {
        let next = Outline(sharing: self)
        let focus = try next.apply(op, range, text, replacing: selection.map { [$0] } ?? [])
        return focus == 0 ? nil : (next, focus)
    }

    func placingBranch(at source: Int, _ placement: BranchPlacement, target: Int,
                       copy: Bool = false) throws -> (Outline, UInt64)? {
        guard rows.indices.contains(source), rows.indices.contains(target) else { return nil }
        let branch = source..<rows.boundary(from: source + 1, depth: rows[source].depth)
        let depth = rows[target].depth
        let end = rows.boundary(from: target + 1, depth: depth)
        let base = rows[source].depth
        if !copy && base == depth + (placement == .firstChild ? 1 : 0) {
            guard let at = try OutlineBuffer.moveIndex(branch, depth: base, target: target, targetEnd: end,
                                                       targetDepth: depth, placement: placement) else { return nil }
            let next = Outline(sharing: self)
            if at < source { next.rotate(at, source, branch.upperBound) }
            else { next.rotate(source, branch.upperBound, at) }
            return (next, rows[source].id)
        }
        let original = rows.materialize(branch)
        let buffer = try OutlineBuffer(original, nextID: nextID)
        guard let at = try buffer.relocate(source: source, target: target, targetEnd: end, targetDepth: depth,
                                           placement: placement, copy: copy) else { return nil }
        var moved = try buffer.rows()
        assert(moved.count == original.count)
        for i in moved.indices { moved[i].runs = original[i].runs }
        let next = Outline(sharing: self)
        next.nextID = try buffer.nextID()
        if copy { next.replace(at..<at, with: moved) }
        else { next.move(branch, to: at, inserting: moved) }
        return (next, moved[0].id)
    }

    // An upward move can cross a selected child of the preceding branch.
    // Move that child first. Insertions and deletions still work backwards.
    func editingRows(_ op: Edit, _ ranges: [(rows: ClosedRange<Int>, neighbor: String)]) throws -> (Outline, [UInt64])? {
        guard !ranges.isEmpty else { return nil }
        let next = Outline(sharing: self)
        var pending = ranges.indices
        var ids = [UInt64](repeating: 0, count: ranges.count)
        while let index = op == .up ? pending.popFirst() : pending.popLast() {
            let (range, neighbor) = ranges[index]
            guard range.lowerBound >= 0, range.upperBound < rows.count,
                  index == ranges.startIndex || ranges[ranges.index(before: index)].rows.upperBound < range.lowerBound
            else { return nil }
            let id = try next.apply(op, range, neighbor)
            guard id != 0 else { return nil }
            ids[index] = id
        }
        return (next, ids)
    }

    typealias Replacement = (rows: ClosedRange<Int>, text: String, selections: [NSRange])

    func replacing(_ edits: [(rows: ClosedRange<Int>, text: String)], pasting: Bool = false,
                   suffix: String = "") throws -> (Outline, UInt64)? {
        try replacing(edits.map { ($0.rows, $0.text, []) }, pasting: pasting, suffix: suffix)
    }

    // Edits cover disjoint rows in document order. Publish only the fully edited copy.
    func replacing(_ edits: [Replacement], pasting: Bool = false, suffix: String = "",
                   splits: [SplitSelection] = []) throws -> (Outline, UInt64)? {
        assert(pasting || suffix.isEmpty)
        let next = Outline(sharing: self)
        var limit = rows.count
        var focus: UInt64 = 0
        for index in edits.indices.reversed() {
            let edit = edits[index]
            guard edit.rows.lowerBound >= 0, edit.rows.upperBound < limit else { return nil }
            limit = edit.rows.lowerBound
            let op: Edit = pasting && index == 0 ? .paste : .replace
            focus = try next.apply(op, edit.rows, edit.text, replacing: edit.selections, suffix: op == .paste ? suffix : "")
            if focus == 0 {
                guard op == .replace else { return nil }
                let original = rows[edit.rows].map(\.text).joined(separator: "\n")
                guard original.utf8.elementsEqual(edit.text.utf8) else { return nil }
                focus = rows[edit.rows.upperBound].id
            }
        }
        guard focus != 0 else { return nil }
        for split in splits { try next.restoreSplitRuns(from: self, split) }
        // A normalized match consumes the selection without registering an empty undo step.
        if next.unchangedEnds == nil { return (self, focus) }
        if !pasting, edits.count > 1, edits.allSatisfy({ $0.rows.count == 1 && !$0.text.utf8.contains(10) }) {
            next.replacedText = IndexSet(edits.map { $0.rows.lowerBound })
        }
        return (next, focus)
    }

    func data() throws -> Data {
        try OutlineFileFormatting.encode(rows, nextID: nextID)
    }
}
