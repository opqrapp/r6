import Foundation

extension WorkspacePart {
    var validInlineStyle: Bool {
        if marks == nil && href == nil { return true }
        return type == .text && text?.isEmpty == false && marks != 0
            && InlineStyle(marks: marks ?? 0, href: href).isValid
    }
}

extension Array where Element == WorkspacePart {
    // Attachment tokens and escaped private-use characters each occupy one UTF-16 unit.
    var inlineRuns: [InlineRun] {
        guard contains(where: { $0.marks != nil || $0.href != nil }) else { return [] }
        var result: [InlineRun] = []
        var offset = 0
        for part in self where part.type != .style {
            guard let text = part.text else { offset += 1; continue }
            let style = InlineStyle(marks: part.marks ?? 0, href: part.href)
            let length = text.utf16.count
            result.appendRun(from: offset, to: offset + length, style)
            offset += length
        }
        return result
    }

    // Iterate both ordered sequences once. Preserve unrelated metadata, attachment
    // identity, and the exact original boundaries on an unchanged round trip.
    func formatted(with runs: [InlineRun]) -> [WorkspacePart] {
        guard inlineRuns != runs else { return self }
        var result: [WorkspacePart] = []
        var offset = 0
        var next = runs[...]
        for var part in self {
            guard let text = part.text else {
                result.append(part)
                offset += 1
                continue
            }
            let end = offset + text.utf16.count
            let source = text as NSString
            let base = offset
            if text.isEmpty { result.append(part) }
            while offset < end {
                while let run = next.first, NSMaxRange(run.range) <= offset { next = next.dropFirst() }
                let limit: Int
                if let run = next.first, run.range.location <= offset {
                    part.marks = run.style.marks == 0 ? nil : run.style.marks
                    part.href = run.style.href
                    limit = Swift.min(end, NSMaxRange(run.range))
                } else {
                    part.marks = nil
                    part.href = nil
                    limit = Swift.min(end, next.first?.range.location ?? end)
                }
                assert(limit > offset)
                let piece = source.substring(with: NSRange(location: offset - base, length: limit - offset))
                var last = result.last
                last?.text = nil
                part.text = nil
                if part == last, !piece.isEmpty {
                    result[result.count - 1].text?.append(piece)
                } else {
                    part.text = piece
                    result.append(part)
                }
                offset = limit
            }
        }
        return result
    }
}
