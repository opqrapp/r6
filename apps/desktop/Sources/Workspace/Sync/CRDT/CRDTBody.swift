import Foundation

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
    private var attributes: WorkspacePart?

    init(_ content: [WorkspacePart]) {
        parts = content.dropFirst(content.first?.type == .style ? 1 : 0)
    }

    mutating func next(backwards: Bool = false) -> Atom? {
        while text.isEmpty {
            guard var part = backwards ? parts.popLast() : parts.popFirst() else { return nil }
            guard let value = part.text else { return .object(part) }
            text = value[...].unicodeScalars
            part.text = nil
            attributes = part == WorkspacePart(type: .text) ? nil : part
        }
        let scalar = backwards ? text.removeLast() : text.removeFirst()
        return .scalar(scalar, attributes)
    }

    /// Advance through this body once, optionally copying the run into the
    /// output. Keep attachment metadata and avoid repeatedly copying long text.
    mutating func take(_ count: Int, retain: Bool, into result: inout [WorkspacePart]) throws {
        var remaining = count
        while remaining > 0 {
            if text.isEmpty {
                guard var part = parts.popFirst() else { throw SyncFailure.invalid }
                guard let value = part.text else {
                    if retain { result.append(part) }
                    remaining -= 1
                    continue
                }
                text = value[...].unicodeScalars
                part.text = nil
                attributes = part == WorkspacePart(type: .text) ? nil : part
            }
            let end = text.index(text.startIndex, offsetBy: remaining, limitedBy: text.endIndex) ?? text.endIndex
            let portion = text[..<end]
            if retain, !portion.isEmpty {
                if attributes == nil, let last = result.last, last.type == .text, last.name == nil,
                   last.width == nil, last.caption == nil {
                    result[result.count - 1].text?.unicodeScalars.append(contentsOf: portion)
                } else {
                    var part = attributes ?? WorkspacePart(type: .text)
                    part.text = String(portion)
                    result.append(part)
                }
            }
            remaining -= portion.count
            text = text[end...]
        }
    }
}
