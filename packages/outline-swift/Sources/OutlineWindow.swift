import Foundation

extension OutlineRows {
    // Like Blood's branch commands, include the last selected row's descendants.
    // A shallower row inside the selection means it crosses a parent boundary.
    func siblingSwap(_ op: Edit, _ range: ClosedRange<Int>) -> (Int, Int, Int)? {
        assert(op == .up || op == .down)
        let first = range.lowerBound
        let depth = self[first].depth
        guard boundary(from: first + 1, depth: depth - 1) > range.upperBound else { return nil }
        let stop = boundary(from: range.upperBound + 1, depth: depth)
        if op == .up {
            guard let prev = previousBoundary(before: first, depth: depth), self[prev].depth == depth else {
                return nil
            }
            return (prev, first, stop)
        }
        guard stop < count, self[stop].depth == depth else { return nil }
        return (first, stop, boundary(from: stop + 1, depth: depth))
    }

    func materialize(_ range: Range<Int>) -> [Row] {
        precondition(range.lowerBound >= 0 && range.upperBound <= count)
        var iterator = makeIterator(startingAt: range.lowerBound)
        return (0..<range.count).map { _ in iterator.next()! }
    }

    // Blood can repair the descendants immediately following a replacement.
    // Stop at a surviving row no deeper than any affected row, including that
    // neighbor for commands that return it as the new cursor.
    func window(_ op: Edit, _ range: ClosedRange<Int>, _ text: String) -> Range<Int> {
        let first = range.lowerBound
        let end = range.upperBound + 1
        var left = first
        var right = end
        let depth = self[first].depth
        switch op {
        case .up, .down:
            preconditionFailure("Sibling swaps stay in the rope")
        case .outdent:
            // The destination may follow arbitrarily many unmodified siblings.
            return first..<boundary(from: end, depth: depth)
        case .upRows, .downRows:
            // Parsing and validation of the command itself remain in Blood.
            guard let width = text.isEmpty ? 1 : Int(text), width > 0 else { return indices }
            if op == .upRows {
                guard width <= first else { return indices }
                left -= width
            } else {
                guard width <= count - end else { return indices }
                right += width
            }
        case .firstChild, .splitChild, .duplicate, .groupRows:
            return first..<end
        case .pasteRows, .indentRows:
            return Swift.max(0, first - 1)..<end
        case .split:
            return first..<end
        case .newRow where first == range.upperBound:
            return first..<end
        case .backspace, .deleteRows:
            let limit = first == 0 ? 0 : self[first - 1].depth + 1
            let stop = boundary(from: end, depth: limit)
            return Swift.max(0, first - 1)..<(stop < count ? stop + 1 : count)
        default:
            break
        }

        // The previous row determines indentation, joining and orphan promotion.
        let start = Swift.max(0, left - 1)
        var floor = depth
        for i in left..<right {
            if floor == 0 { break }
            floor = Swift.min(floor, self[i].depth)
        }
        let stop = boundary(from: right, depth: floor)
        return start..<(stop < count ? stop + 1 : count)
    }
}
