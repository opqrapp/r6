import Foundation

/// A persistent AVL rope. An undo target or autosave owns a root, not a chain
/// of edits. An edit copies the touched leaves and their paths to the root.
struct OutlineRows: RandomAccessCollection, Sendable {
    private final class Node: Sendable {
        static let capacity = 64
        let children: (left: Node, right: Node)?
        let items: [Row]
        let ends: [Int]
        let height: Int
        let count: Int
        let length: Int
        let minDepth: Int
        let maxDepth: Int
        let minID: UInt64
        let maxID: UInt64
        let numberedCount: Int
        let hasCode: Bool
        let hasChecked: Bool

        init(_ items: [Row]) {
            assert((1...Self.capacity).contains(items.count))
            children = nil
            self.items = items
            height = 1
            count = items.count
            var offsets: [Int] = []
            offsets.reserveCapacity(items.count)
            var length = 0, low = Int.max, high = 0
            var first = UInt64.max, last: UInt64 = 0
            var numbered = 0, code = false, checked = false
            for row in items {
                length += row.text.utf16.count + 1
                offsets.append(length)
                low = Swift.min(low, row.depth)
                high = Swift.max(high, row.depth)
                first = Swift.min(first, row.id)
                last = Swift.max(last, row.id)
                if row.style == .numbered { numbered += 1 }
                if row.style == .code { code = true }
                if row.style == .checked { checked = true }
            }
            ends = offsets
            self.length = length
            minDepth = low
            maxDepth = high
            minID = first
            maxID = last
            numberedCount = numbered
            hasCode = code
            hasChecked = checked
        }

        init(_ left: Node, _ right: Node) {
            assert(abs(left.height - right.height) <= 1)
            children = (left, right)
            items = []
            ends = []
            height = 1 + Swift.max(left.height, right.height)
            count = left.count + right.count
            length = left.length + right.length
            minDepth = Swift.min(left.minDepth, right.minDepth)
            maxDepth = Swift.max(left.maxDepth, right.maxDepth)
            minID = Swift.min(left.minID, right.minID)
            maxID = Swift.max(left.maxID, right.maxID)
            numberedCount = left.numberedCount + right.numberedCount
            hasCode = left.hasCode || right.hasCode
            hasChecked = left.hasChecked || right.hasChecked
        }

        static func build(_ rows: ArraySlice<Row>) -> Node {
            if rows.count <= capacity { return Node(Array(rows)) }
            let mid = rows.startIndex + rows.count / 2
            return Node(build(rows[..<mid]), build(rows[mid...]))
        }

        // A join changes the height of one child by at most one on the way back up.
        private static func balanced(_ a: Node, _ b: Node) -> Node {
            assert(abs(a.height - b.height) <= 2)
            if a.height > b.height + 1, let (l, r) = a.children {
                if r.height > l.height, let (rl, rr) = r.children {
                    return Node(Node(l, rl), Node(rr, b))
                }
                return Node(l, Node(r, b))
            }
            if b.height > a.height + 1, let (l, r) = b.children {
                if l.height > r.height, let (ll, lr) = l.children {
                    return Node(Node(a, ll), Node(lr, r))
                }
                return Node(Node(a, l), r)
            }
            return Node(a, b)
        }

        private static func join(_ a: Node?, _ b: Node?) -> Node? {
            guard let a else { return b }
            guard let b else { return a }
            if a.height > b.height + 1, let (l, r) = a.children {
                return balanced(l, join(r, b)!)
            }
            if b.height > a.height + 1, let (l, r) = b.children {
                return balanced(join(a, l)!, r)
            }
            if a.height == 1, b.height == 1, a.count + b.count <= capacity {
                return Node(a.items + b.items)
            }
            return Node(a, b)
        }

        func replacing(_ range: Range<Int>, with rows: [Row]) -> Node? {
            assert(range.lowerBound >= 0 && range.upperBound <= count)
            if range.count == count { return rows.isEmpty ? nil : Node.build(rows[...]) }
            guard let (left, right) = children else {
                var result = items
                result.replaceSubrange(range, with: rows)
                return Node.build(result[...])
            }
            let pivot = left.count
            if range.upperBound <= pivot { return Self.join(left.replacing(range, with: rows), right) }
            let end = range.upperBound - pivot
            if range.lowerBound >= pivot {
                return Self.join(left, right.replacing((range.lowerBound - pivot)..<end, with: rows))
            }
            return Self.join(left.replacing(range.lowerBound..<pivot, with: rows),
                             right.replacing(0..<end, with: []))
        }

        // Split only the search path. Whole subtrees can change position without
        // re-reading a single row or rebuilding their summaries.
        private func split(at index: Int) -> (Node?, Node?) {
            assert((0...count).contains(index))
            if index == 0 { return (nil, self) }
            if index == count { return (self, nil) }
            guard let (left, right) = children else {
                return (Node(Array(items[..<index])), Node(Array(items[index...])))
            }
            if index == left.count { return (left, right) }
            if index < left.count {
                let (prefix, rest) = left.split(at: index)
                return (prefix, Self.join(rest, right))
            }
            let (rest, suffix) = right.split(at: index - left.count)
            return (Self.join(left, rest), suffix)
        }

        func rotating(_ first: Int, _ middle: Int, _ last: Int) -> Node {
            let (left, right) = split(at: middle)
            let (prefix, a) = left!.split(at: first)
            let (b, suffix) = right!.split(at: last - middle)
            return Self.join(Self.join(prefix, b), Self.join(a, suffix))!
        }

        func find(_ id: UInt64, base: Int) -> Int? {
            guard id >= minID, id <= maxID else { return nil }
            if let (left, right) = children {
                return left.find(id, base: base) ?? right.find(id, base: base + left.count)
            }
            return items.firstIndex { $0.id == id }.map { base + $0 }
        }

        func styleIndices(_ style: RowStyle, base: Int, result: inout [Int]) {
            assert(style == .code || style == .numbered)
            guard style == .code ? hasCode : numberedCount > 0 else { return }
            if let (left, right) = children {
                left.styleIndices(style, base: base, result: &result)
                right.styleIndices(style, base: base + left.count, result: &result)
            } else {
                for i in items.indices where items[i].style == style { result.append(base + i) }
            }
        }

        func boundary(from index: Int, depth: Int) -> Int? {
            guard index < count, minDepth <= depth else { return nil }
            if let (left, right) = children {
                if let found = left.boundary(from: index, depth: depth) { return found }
                return right.boundary(from: Swift.max(0, index - left.count), depth: depth).map { left.count + $0 }
            }
            return (index..<count).first { items[$0].depth <= depth }
        }

        func previousBoundary(before index: Int, depth: Int) -> Int? {
            guard index > 0, minDepth <= depth else { return nil }
            if let (left, right) = children {
                if let found = right.previousBoundary(before: index - left.count, depth: depth) {
                    return left.count + found
                }
                return left.previousBoundary(before: Swift.min(index, left.count), depth: depth)
            }
            return (0..<index).last { items[$0].depth <= depth }
        }
    }

    private var root: Node?
    var startIndex: Int { 0 }
    var endIndex: Int { root?.count ?? 0 }
    var indices: Range<Int> { 0..<endIndex }
    var maxDepth: Int { root?.maxDepth ?? 0 }
    var numberedCount: Int { root?.numberedCount ?? 0 }
    var hasCode: Bool { root?.hasCode == true }
    var hasChecked: Bool { root?.hasChecked == true }

    init(_ rows: [Row]) {
        root = rows.isEmpty ? nil : Node.build(rows[...])
    }

    subscript(index: Int) -> Row {
        get {
            precondition(indices.contains(index))
            var node = root!, offset = index
            while let (left, right) = node.children {
                if offset < left.count { node = left }
                else {
                    offset -= left.count
                    node = right
                }
            }
            return node.items[offset]
        }
        set {
            precondition(indices.contains(index))
            replaceSubrange(index..<(index + 1), with: [newValue])
        }
    }

    mutating func replaceSubrange(_ range: Range<Int>, with rows: [Row]) {
        precondition(range.lowerBound >= 0 && range.upperBound <= count)
        if let root { self.root = root.replacing(range, with: rows) }
        else { self = OutlineRows(rows) }
    }

    mutating func rotate(_ first: Int, _ middle: Int, _ last: Int) {
        precondition(0 <= first && first < middle && middle < last && last <= count)
        root = root!.rotating(first, middle, last)
    }

    mutating func insert(_ row: Row, at index: Int) {
        replaceSubrange(index..<index, with: [row])
    }

    @discardableResult
    mutating func remove(at index: Int) -> Row {
        let old = self[index]
        replaceSubrange(index..<(index + 1), with: [])
        return old
    }

    func index(ofID id: UInt64) -> Int? { root?.find(id, base: 0) }

    func codeIndices() -> [Int] {
        var result: [Int] = []
        root?.styleIndices(.code, base: 0, result: &result)
        return result
    }

    func numberedIndices() -> [Int] {
        var result: [Int] = []
        result.reserveCapacity(numberedCount)
        root?.styleIndices(.numbered, base: 0, result: &result)
        return result
    }

    // Skip whole branches whose minimum depth is deeper than the requested boundary.
    func boundary(from index: Int, depth: Int) -> Int {
        precondition((0...count).contains(index))
        return root?.boundary(from: index, depth: depth) ?? count
    }

    func previousBoundary(before index: Int, depth: Int) -> Int? {
        precondition((0...count).contains(index))
        return root?.previousBoundary(before: index, depth: depth)
    }

    // Include a virtual separator after the final row, just like the layout loop.
    func start(_ index: Int) -> Int {
        precondition((0...count).contains(index))
        guard var node = root else { return 0 }
        var offset = index, length = 0
        while let (left, right) = node.children {
            if offset < left.count { node = left }
            else {
                offset -= left.count
                length += left.length
                node = right
            }
        }
        return length + (offset > 0 ? node.ends[offset - 1] : 0)
    }

    func index(atUTF16 position: Int) -> Int {
        guard var node = root else { return 0 }
        var offset = Swift.max(0, Swift.min(position, node.length - 1))
        var base = 0
        while let (left, right) = node.children {
            if offset < left.length { node = left }
            else {
                offset -= left.length
                base += left.count
                node = right
            }
        }
        return base + node.ends.firstIndex { offset < $0 }!
    }

    struct Iterator: IteratorProtocol {
        private var pending: [Node] = []
        private var leaf = [Row]().makeIterator()

        fileprivate init(_ rows: OutlineRows, startingAt index: Int) {
            precondition((0...rows.count).contains(index))
            guard index < rows.count, var node = rows.root else { return }
            var offset = index
            while let (left, right) = node.children {
                if offset < left.count {
                    pending.append(right)
                    node = left
                } else {
                    offset -= left.count
                    node = right
                }
            }
            leaf = node.items.makeIterator()
            for _ in 0..<offset { _ = leaf.next() }
        }

        mutating func next() -> Row? {
            if let item = leaf.next() { return item }
            while let node = pending.popLast() {
                if let (left, right) = node.children {
                    pending.append(right)
                    pending.append(left)
                } else {
                    leaf = node.items.makeIterator()
                    return leaf.next()
                }
            }
            return nil
        }
    }

    func makeIterator() -> Iterator { Iterator(self, startingAt: 0) }

    func makeIterator(startingAt index: Int) -> Iterator {
        Iterator(self, startingAt: index)
    }
}
