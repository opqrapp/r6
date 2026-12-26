import Foundation

extension SyncRow {
    /// Assign fresh IDs only to new atoms. A single autosave can contain edits
    /// in more than one place. Keep the unchanged islands between them too.
    func edited(from old: SyncRow, hint: CRDTEditHint? = nil) throws -> SyncRow {
        var last: CRDTSpan?
        return try edited(from: old, continuing: &last, hint: hint)
    }

    func edited(from old: SyncRow, continuing last: inout CRDTSpan?, hint: CRDTEditHint? = nil) throws -> SyncRow {
        guard old.id == id else { throw SyncFailure.invalid }
        let retained = CRDTEdit.retained(from: old.content, to: content, hint: hint)
        var cursor = SpanCursor(old)
        var source = 0
        var target = 0
        var output: [CRDTSpan] = []
        for run in retained {
            if run.target > target {
                // A replacement stays at the start of the removed range. A
                // concurrent insertion past that range should still follow it.
                let added = try CRDTSpan.inserting(run.target - target, after: output.last,
                                                   before: cursor.first?.first, continuing: &last)
                output.appendRun(added)
            }
            try cursor.skip(run.source - source)
            try cursor.take(run.count, into: &output)
            source = run.source + run.count
            target = run.target + run.count
        }
        try CRDTSpan.validate(output, content: content)
        return SyncRow(id: id, parent: parent, rank: rank, content: content, crdt: output)
    }
}

enum CRDTEdit {
    struct Run: Sendable {
        let source: Int
        let target: Int
        var count: Int
    }

    static func retained(from old: [WorkspacePart], to new: [WorkspacePart], hint: CRDTEditHint? = nil) -> [Run] {
        let oldCount = CRDTBody.count(old)
        let newCount = CRDTBody.count(new)
        let limit = min(oldCount, newCount)
        var head = 0
        var tail = 0
        if old.count == 1, new.count == 1, let a = old[0].text, let b = new[0].text,
           old[0] == WorkspacePart(type: .text, text: a), new[0] == WorkspacePart(type: .text, text: b) {
            // Long, plain lines need no per-scalar attachment or attribute comparisons.
            for (x, y) in zip(a.unicodeScalars, b.unicodeScalars) {
                guard x == y else { break }
                head += 1
            }
            for (x, y) in zip(a.unicodeScalars.reversed(), b.unicodeScalars.reversed()) {
                guard tail < limit - head, x == y else { break }
                tail += 1
            }
        } else {
            var left = CRDTBody(old)
            var right = CRDTBody(new)
            while head < limit, left.next() == right.next() { head += 1 }
            var endLeft = CRDTBody(old)
            var endRight = CRDTBody(new)
            while tail < limit - head, endLeft.next(backwards: true) == endRight.next(backwards: true) {
                tail += 1
            }
        }
        // Resolve only ambiguous insertions or deletions. Replacements with
        // distinct interiors still retain all the ordinary matching islands.
        if head + tail == limit, let suffix = hint?.matchingSuffix(from: old, to: new, retained: tail),
           suffix > tail, suffix <= limit {
            head = limit - suffix
            tail = suffix
        }
        var runs: [Run] = []
        if head > 0 { runs.append(Run(source: 0, target: 0, count: head)) }
        if oldCount - tail > head, newCount - tail > head {
            appendMatches(from: old, to: new, head: head, sourceEnd: oldCount - tail, targetEnd: newCount - tail,
                          into: &runs)
        }
        // A zero-length sentinel also handles an insertion at the end.
        runs.append(Run(source: oldCount - tail, target: newCount - tail, count: tail))
        return runs
    }

    // Use bounded windows for Myers' worst case. Once aligned, scan equal
    // text linearly so two distant edits preserve the whole interval between.
    private static func appendMatches(from old: [WorkspacePart], to new: [WorkspacePart], head: Int,
                                      sourceEnd: Int, targetEnd: Int, into runs: inout [Run]) {
        var left = CRDTBody(old)
        var right = CRDTBody(new)
        for _ in 0..<head {
            _ = left.next()
            _ = right.next()
        }
        var source = head
        var target = head
        for _ in 0..<32 {
            guard source < sourceEnd, target < targetEnd else { break }
            var lhs = left
            var rhs = right
            let a = (0..<min(512, sourceEnd - source)).compactMap { _ in lhs.next() }
            let b = (0..<min(512, targetEnd - target)).compactMap { _ in rhs.next() }
            let window = matches(a, b, source: source, target: target)
            if a.count == sourceEnd - source, b.count == targetEnd - target {
                runs.append(contentsOf: window)
                break
            }
            guard let index = window.lastIndex(where: { $0.count >= 8 }) else { break }
            runs.append(contentsOf: window[...index])
            let match = window[index]
            while source < match.source + match.count {
                _ = left.next()
                source += 1
            }
            while target < match.target + match.count {
                _ = right.next()
                target += 1
            }
            var continuation = Run(source: source, target: target, count: 0)
            while source < sourceEnd, target < targetEnd {
                lhs = left
                rhs = right
                guard lhs.next() == rhs.next() else { break }
                left = lhs
                right = rhs
                source += 1
                target += 1
                continuation.count += 1
            }
            if continuation.count > 0 { runs.append(continuation) }
        }
    }

    private static func matches(_ old: [CRDTBody.Atom], _ new: [CRDTBody.Atom],
                                source start: Int, target offset: Int) -> [Run] {
        var runs: [Run] = []
        let difference = new.difference(from: old)
        let removed = IndexSet(difference.removals.map(\.offset))
        let inserted = IndexSet(difference.insertions.map(\.offset))
        let sources = old.indices.filter { !removed.contains($0) }
        let targets = new.indices.filter { !inserted.contains($0) }
        assert(sources.count == targets.count)
        for (source, target) in zip(sources, targets) {
            assert(old[source] == new[target])
            if let last = runs.last, last.source + last.count == start + source, last.target + last.count == offset + target {
                runs[runs.count - 1].count += 1
            } else {
                runs.append(Run(source: start + source, target: offset + target, count: 1))
            }
        }
        return runs
    }
}

private extension CollectionDifference<CRDTBody.Atom>.Change {
    var offset: Int {
        switch self {
        case let .insert(index, _, _), let .remove(index, _, _): index
        }
    }
}
