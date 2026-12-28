import Foundation

extension SyncRow {
    var hasInlineFormatting: Bool { content.contains { $0.marks != nil || $0.href != nil } }
}

/// Attachments are indivisible. Text uses Unicode scalars so the Mac and Go
/// agree on lengths, including decomposed Hangul and emoji joined by ZWJs.
struct CRDTBody {
    enum Atom: Equatable {
        case scalar(Unicode.Scalar, WorkspacePart?)
        case object(WorkspacePart)

        var utf16Count: Int {
            switch self {
            case .scalar(let scalar, _): scalar.utf16.count
            case .object: 1
            }
        }
    }

    static func count(_ content: [WorkspacePart]) -> Int {
        content.reduce(0) { sum, part in
            sum + (part.type == .style ? 0 : part.text?.unicodeScalars.count ?? 1)
        }
    }

    private var parts: ArraySlice<WorkspacePart>
    private var text = ""[...].unicodeScalars
    private var attributes = WorkspacePart(type: .text)
    private var identity: WorkspacePart?
    private var buffered = 0

    init(_ content: [WorkspacePart]) {
        parts = content.dropFirst(content.first?.type == .style ? 1 : 0)
    }

    private mutating func load(backwards: Bool = false) -> Bool {
        while text.isEmpty && buffered == 0 {
            guard var part = backwards ? parts.popLast() : parts.popFirst() else { return false }
            guard let value = part.text else {
                attributes = part
                buffered = 1
                return true
            }
            text = value[...].unicodeScalars
            part.text = nil
            attributes = part
            // Formatting changes a scalar in place. A fresh ID would detach
            // comment anchors and duplicate the letter on a concurrent edit.
            part.marks = nil
            part.href = nil
            identity = part == WorkspacePart(type: .text) ? nil : part
        }
        return true
    }

    mutating func next(backwards: Bool = false) -> Atom? {
        guard load(backwards: backwards) else { return nil }
        buffered = 0
        if text.isEmpty { return .object(attributes) }
        let scalar = backwards ? text.removeLast() : text.removeFirst()
        return .scalar(scalar, identity)
    }

    // A merge advances all three bodies at the nearest part boundary. Cache
    // the scalar count so one long run against many short runs stays linear.
    private mutating func available() throws -> Int {
        guard load() else { throw SyncFailure.invalid }
        if buffered == 0 { buffered = text.count }
        assert(buffered > 0)
        return buffered
    }

    private mutating func consume(_ count: Int, retaining unit: WorkspacePart?, into result: inout [WorkspacePart]) {
        assert(count > 0 && count <= buffered)
        if text.isEmpty {
            assert(count == 1 && buffered == 1)
            buffered = 0
            if let unit { result.append(unit) }
            return
        }
        let end = count == buffered ? text.endIndex : text.index(text.startIndex, offsetBy: count)
        if var part = unit {
            var prior = result.last
            prior?.text = nil
            if prior == part, part.name == nil, part.width == nil, part.caption == nil {
                result[result.index(before: result.endIndex)].text?.unicodeScalars.append(contentsOf: text[..<end])
            } else {
                part.text = String(text[..<end])
                result.append(part)
            }
        }
        buffered -= count
        text = text[end...]
    }

    mutating func take(_ count: Int, retain: Bool, into result: inout [WorkspacePart]) throws {
        var remaining = count
        while remaining > 0 {
            let step = try min(remaining, available())
            consume(step, retaining: retain ? attributes : nil, into: &result)
            remaining -= step
        }
    }

    mutating func merge(_ count: Int, base: inout CRDTBody, peer: inout CRDTBody,
                        into result: inout [WorkspacePart]) throws {
        var remaining = count
        while remaining > 0 {
            let step = try min(remaining, available(), base.available(), peer.available())
            guard text.isEmpty == peer.text.isEmpty, text.isEmpty == base.text.isEmpty else { throw SyncFailure.invalid }
            var resultPart = attributes
            if !text.isEmpty { resultPart.mergeFormatting(base: base.attributes, peer: peer.attributes) }
            consume(step, retaining: resultPart, into: &result)
            base.consume(step, retaining: nil, into: &result)
            peer.consume(step, retaining: nil, into: &result)
            remaining -= step
        }
    }
}

private extension WorkspacePart {
    mutating func mergeFormatting(base: Self, peer: Self) {
        // Each bit is an independent toggle. Either author can turn it on
        // from an unset base, or turn it off from a set base.
        let before = base.marks ?? 0
        let left = marks ?? 0
        let right = peer.marks ?? 0
        let merged = (left & right) | ((left | right) & ~before)
        marks = merged == 0 ? nil : merged
        if href == base.href {
            href = peer.href
        } else if peer.href != base.href, (href ?? "").utf8.lexicographicallyPrecedes((peer.href ?? "").utf8) {
            href = peer.href
        }
    }
}
