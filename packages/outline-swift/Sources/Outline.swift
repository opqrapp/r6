import Foundation

enum Edit: UInt64 {
    case replace = 1, split, firstChild, backspace, indent, outdent, up, down
    case duplicate, deleteRows, newRow, indentRows, outdentRows, upRows, downRows
    case paste, pasteRows, splitChild, groupRows, replaceParagraphs
}

enum BranchPlacement: UInt64 {
    case before = 1, after, firstChild
}

// Raw values are shared with the Blood core and persisted in documents.
enum RowStyle: Int, Codable, Sendable, CaseIterable {
    case normal = 0
    case heading1 = 1, heading2 = 2, heading3 = 3, heading4 = 4, heading5 = 5, heading6 = 6
    case quote = 7, numbered = 8, unchecked = 9, checked = 10, code = 11
}

extension String {
    var isCodeLanguageID: Bool {
        guard (1...32).contains(utf8.count) else { return false }
        for (index, byte) in utf8.enumerated() {
            switch byte {
            case 97...122, 48...57: continue
            case 45, 95: if index == 0 { return false }
            default: return false
            }
        }
        return true
    }

    // Swift treats CRLF as one Character, preserving one soft break per source line.
    var codeLines: String {
        split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\u{2028}")
    }

    var plainLines: String { replacingOccurrences(of: "\u{2028}", with: "\n") }
}

struct Row {
    let id: UInt64
    let depth: Int
    var text: String
    var style: RowStyle = .normal
    var language: String?
    var storedText: String { style == .code ? text.plainLines : text }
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
        let infoCount = 4
        var info = [UInt64](repeating: 0, count: infoCount)
        var buffer = [UInt8](repeating: 0, count: 256)
        repeat {
            let count = buffer.count
            let id = try Self.checked(r6_row(handle, UInt64(rows.count), &info, infoCount, &buffer, count))
            guard id != 0, let rawStyle = Int(exactly: info[3]), let style = RowStyle(rawValue: rawStyle)
            else { throw CocoaError(.fileReadCorruptFile) }
            let length = Int(info[2])
            if length > count {
                buffer = [UInt8](repeating: 0, count: length)
                continue
            }
            if rows.isEmpty { rows.reserveCapacity(Int(info[0])) }
            let text = String(decoding: buffer.prefix(length), as: UTF8.self)
            var row = Row(id: id, depth: Int(info[1]), text: text, style: style)
            if style == .code {
                // The row buffer is always at least 256 bytes and language IDs are bounded to 32.
                let size = try Self.checked(r6_row_language(handle, UInt64(rows.count), &buffer, count))
                guard size <= 32 else { throw CocoaError(.fileReadCorruptFile) }
                if size > 0 { row.language = String(decoding: buffer.prefix(Int(size)), as: UTF8.self) }
            }
            rows.append(row)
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
        guard rows.indices.contains(index) else { throw CocoaError(.coderInvalidValue) }
        let code = rows[index].style == .code
        guard !text.contains(where: { $0.isNewline && !(code && $0 == "\u{2028}") }) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        guard !rows[index].text.utf8.elementsEqual(text.utf8) else { return }
        guard try apply(.replace, index...index, text) != 0 else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        rows[index].text = text
    }

    func setStyle(_ style: RowStyle, at index: Int) throws {
        guard rows.indices.contains(index) else { throw CocoaError(.coderInvalidValue) }
        guard rows[index].style != style else { return }
        let id = try Self.checked(r6_set_style(handle, UInt64(index), UInt64(style.rawValue)))
        guard id == rows[index].id else { throw CocoaError(.coderInvalidValue) }
        rows[index].style = style
        if style != .code { rows[index].language = nil }
    }

    func setLanguage(_ language: String?, at index: Int) throws {
        guard rows.indices.contains(index), rows[index].style == .code,
              language?.isCodeLanguageID != false else { throw CocoaError(.coderInvalidValue) }
        guard rows[index].language != language else { return }
        var key = language ?? ""
        let id = try key.withUTF8 {
            try Self.checked(r6_set_language(handle, UInt64(index), $0.baseAddress, $0.count))
        }
        guard id == rows[index].id else { throw CocoaError(.coderInvalidValue) }
        rows[index].language = language
    }

    func copying() throws -> Outline {
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        next.rows = rows
        return next
    }

    // Keep the prior tree for undo only on structural edits. Typing updates one row.
    func editing(_ op: Edit, _ range: ClosedRange<Int>, _ text: String = "") throws -> (Outline, UInt64)? {
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        let focus = try next.apply(op, range, text)
        guard focus != 0 else { return nil }
        try next.readRows()
        return (next, focus)
    }

    func placingBranch(at source: Int, _ placement: BranchPlacement, target: Int,
                       copy: Bool = false) throws -> (Outline, UInt64)? {
        guard rows.indices.contains(source), rows.indices.contains(target) else { return nil }
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        let id = try Self.checked(r6_place_branch(next.handle, UInt64(source), UInt64(target), placement.rawValue, copy))
        guard id != 0 else { return nil }
        try next.readRows()
        return (next, id)
    }

    // An upward move can cross a selected child of the preceding branch.
    // Move that child first. Insertions and deletions still work backwards.
    func editingRows(_ op: Edit, _ ranges: [(rows: ClosedRange<Int>, neighbor: String)]) throws -> (Outline, [UInt64])? {
        guard !ranges.isEmpty else { return nil }
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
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
        try next.readRows()
        return (next, ids)
    }

    // Edits cover disjoint rows in document order. Publish only the fully edited copy.
    func replacing(_ edits: [(rows: ClosedRange<Int>, text: String)], pasting: Bool = false,
                   suffix: String = "") throws -> (Outline, UInt64)? {
        assert(pasting || suffix.isEmpty)
        let next = try Outline(handle: Self.checked(r6_copy(handle)))
        var limit = rows.count
        var focus: UInt64 = 0
        var changed = false
        for index in edits.indices.reversed() {
            let edit = edits[index]
            guard edit.rows.lowerBound >= 0, edit.rows.upperBound < limit else { return nil }
            limit = edit.rows.lowerBound
            let op: Edit = pasting && index == 0 ? .paste : .replace
            focus = try next.apply(op, edit.rows, edit.text)
            if focus == 0 {
                // A valid paste always returns its destination, even after normalizing indentation.
                guard op == .replace else { return nil }
                let original = rows[edit.rows].map(\.text).joined(separator: "\n")
                guard original.utf8.elementsEqual(edit.text.utf8) else { return nil }
                focus = rows[edit.rows.upperBound].id
            } else {
                changed = true
            }
        }
        guard focus != 0 else { return nil }
        if !changed && suffix.isEmpty { return (self, focus) }
        try next.readRows()
        if !suffix.isEmpty {
            guard let index = next.rows.firstIndex(where: { $0.id == focus }) else { return nil }
            try next.setText(next.rows[index].text + suffix, at: index)
        }
        // A normalized match consumes the selection without registering an empty undo step.
        if pasting, edits.count == 1, rows.count == next.rows.count, let range = edits.first?.rows,
           rows[range].elementsEqual(next.rows[range], by: {
               $0.depth == $1.depth && $0.text.utf8.elementsEqual($1.text.utf8)
           }) {
            return (self, focus)
        }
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
