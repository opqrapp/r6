import Foundation

// Repeated mentions share one recipient ID. Positions are UTF-16 in the submitted body.
struct CommentMentionRange: Equatable, Sendable {
    let range: NSRange
    let recipient: Int

    static func validate(_ marks: [Self], body: String, recipients: Int) throws {
        let units = Array(body.utf16)
        var end = 0
        var seen = Set<Int>()
        for mark in marks {
            let start = mark.range.location
            let length = mark.range.length
            guard (0..<recipients).contains(mark.recipient), start >= end, (2...513).contains(length),
                  start <= units.count - length, units[start] == 0x40 else { throw SyncFailure.invalid }
            end = start + length
            guard end == units.count || !UTF16.isTrailSurrogate(units[end]),
                  !units[start..<end].contains(where: { unit in
                      unit == 0x200B || Unicode.Scalar(unit)?.properties.isWhitespace == true
                  }) else { throw SyncFailure.invalid }
            seen.insert(mark.recipient)
        }
        guard !marks.isEmpty, seen.count == recipients else { throw SyncFailure.invalid }
    }
}

// The comment log and wire format use a compact [start, length, recipient index] triple.
extension CommentMentionRange: Codable {
    init(from decoder: Decoder) throws {
        var fields = try decoder.unkeyedContainer()
        range = NSRange(location: try fields.decode(Int.self), length: try fields.decode(Int.self))
        recipient = try fields.decode(Int.self)
        guard fields.isAtEnd else { throw SyncFailure.invalid }
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.unkeyedContainer()
        try fields.encode(range.location)
        try fields.encode(range.length)
        try fields.encode(recipient)
    }
}
