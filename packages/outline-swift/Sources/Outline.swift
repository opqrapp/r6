import Foundation

enum Edit: UInt64 {
    case replace = 1, split, firstChild, backspace, indent, outdent, up, down
}

struct Row {
    let id: UInt64
    let depth: Int
    var text: String
}

@MainActor
final class Outline {
    private static let ready = blood_thread_enter() == 0
    private let handle: UInt64
    private(set) var rows: [Row] = []

    private static func checked(_ result: UInt64) throws -> UInt64 {
        guard blood_last_trap_code() == 0 else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    convenience init(data: Data? = nil) throws {
        guard Self.ready else { throw CocoaError(.executableRuntimeMismatch) }
        let handle = try data.map { bytes in
            try bytes.withUnsafeBytes { raw in
                try Self.checked(r6_open(raw.bindMemory(to: UInt8.self).baseAddress, raw.count))
            }
        } ?? Self.checked(r6_new())
        try self.init(handle: handle)
        try readRows()
    }

    private init(handle: UInt64) throws {
        guard handle != 0 else { throw CocoaError(.fileReadCorruptFile) }
        self.handle = handle
    }

    isolated deinit { _ = r6_close(handle) }

    private func readRows() throws {
        var info = [UInt64](repeating: 0, count: 3)
        var buffer = [UInt8](repeating: 0, count: 256)
        repeat {
            let count = buffer.count
            let id = try Self.checked(r6_row(handle, UInt64(rows.count), &info, 3, &buffer, count))
            guard id != 0 else { throw CocoaError(.fileReadCorruptFile) }
            let length = Int(info[2])
            if length > count {
                buffer = [UInt8](repeating: 0, count: length)
                continue
            }
            if rows.isEmpty { rows.reserveCapacity(Int(info[0])) }
            rows.append(Row(id: id, depth: Int(info[1]), text: String(decoding: buffer.prefix(length), as: UTF8.self)))
        } while rows.count < info[0]
    }

    private func apply(_ op: Edit, _ range: ClosedRange<Int>, _ text: String) throws -> UInt64 {
        var string = text
        return try string.withUTF8 {
            try Self.checked(r6_edit(handle, op.rawValue, UInt64(range.lowerBound),
                                     UInt64(range.upperBound), $0.baseAddress, $0.count))
        }
    }

    func setText(_ text: String, at index: Int) throws {
        guard !text.contains(where: { $0.isNewline }) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        guard !rows[index].text.utf8.elementsEqual(text.utf8) else { return }
        guard try apply(.replace, index...index, text) != 0 else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        rows[index].text = text
    }

    // Keep the prior tree for undo only on structural edits. Typing updates one row.
    func editing(_ op: Edit, _ range: ClosedRange<Int>, _ text: String = "") throws -> (Outline, UInt64)? {
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        let focus = try next.apply(op, range, text)
        guard focus != 0 else { return nil }
        try next.readRows()
        return (next, focus)
    }

    // Edits cover disjoint rows in document order. Publish only the fully edited copy.
    func replacing(_ edits: [(rows: ClosedRange<Int>, text: String)]) throws -> (Outline, UInt64)? {
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        var limit = rows.count
        var focus: UInt64 = 0
        for edit in edits.reversed() {
            guard edit.rows.lowerBound >= 0, edit.rows.upperBound < limit else { return nil }
            limit = edit.rows.lowerBound
            focus = try next.apply(.replace, edit.rows, edit.text)
            if focus == 0 {
                // The core also returns zero for a byte-identical replacement.
                let original = rows[edit.rows].map(\.text).joined(separator: "\n")
                guard original.utf8.elementsEqual(edit.text.utf8) else { return nil }
                focus = rows[edit.rows.upperBound].id
                if edits.count == 1 { return (self, focus) }
            }
        }
        guard focus != 0 else { return nil }
        try next.readRows()
        return (next, focus)
    }

    func data() throws -> Data {
        var buffer = Data(count: max(4096, rows.count * 96))
        while true {
            let length = try buffer.withUnsafeMutableBytes { raw in
                try Self.checked(r6_save(handle, raw.bindMemory(to: UInt8.self).baseAddress, raw.count))
            }
            guard length > 0 else { throw CocoaError(.fileWriteUnknown) }
            if length <= buffer.count {
                buffer.count = Int(length)
                return buffer
            }
            buffer.count = Int(length)
        }
    }
}
