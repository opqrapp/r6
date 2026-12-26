import Foundation

/// A temporary Blood tree for one edit window or one file read/write.
@MainActor
final class OutlineBuffer {
    private static let ready = blood_thread_enter() == 0
    private let handle: UInt64

    private static func checked<T>(_ result: T) throws -> T {
        guard blood_last_trap_code() == 0 else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    private init(handle: UInt64) throws {
        guard handle != 0 else { throw CocoaError(.fileReadCorruptFile) }
        self.handle = handle
    }

    isolated deinit { _ = r6_close(handle) }

    convenience init(data: Data?) throws {
        guard Self.ready else { throw CocoaError(.executableRuntimeMismatch) }
        let handle = try data.map { bytes in
            try bytes.withUnsafeBytes { raw in
                try Self.checked(r6_open(raw.bindMemory(to: UInt8.self).baseAddress, raw.count))
            }
        } ?? Self.checked(r6_new())
        try self.init(handle: handle)
    }

    // The source is a contiguous slice of an existing outline with unique IDs.
    // Its first row can have ancestors outside the window.
    convenience init<C: Collection>(_ rows: C, nextID: UInt64) throws where C.Element == Row {
        guard Self.ready else { throw CocoaError(.executableRuntimeMismatch) }
        guard !rows.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(handle: Self.checked(r6_scratch(nextID)))
        for (index, row) in rows.enumerated() {
            guard let depth = UInt64(exactly: row.depth) else { throw CocoaError(.fileReadCorruptFile) }
            var text = row.text
            let id = try text.withUTF8 {
                try Self.checked(r6_append_row(handle, row.id, depth, UInt64(row.style.rawValue), $0.baseAddress, $0.count))
            }
            guard id != 0, id == row.id else { throw CocoaError(.fileReadCorruptFile) }
            if var key = row.language {
                guard !key.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                let result = try key.withUTF8 {
                    try Self.checked(r6_set_language(handle, UInt64(index), $0.baseAddress, $0.count))
                }
                guard result == id else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
    }

    static func validate(text: String, style: RowStyle, language: String?) throws -> Bool {
        guard ready else { throw CocoaError(.executableRuntimeMismatch) }
        // An empty slice means no language to Blood. A present ID must be nonempty.
        guard language?.isEmpty != true else { return false }
        var body = text
        var key = language ?? ""
        return try body.withUTF8 { bytes in
            try key.withUTF8 {
                try checked(r6_validate(UInt64(style.rawValue), bytes.baseAddress, bytes.count, $0.baseAddress, $0.count))
            }
        }
    }

    func nextID() throws -> UInt64 {
        let id = try Self.checked(r6_next_id(handle))
        guard id > 1 else { throw CocoaError(.fileReadCorruptFile) }
        return id
    }

    func rows() throws -> [Row] {
        var rows: [Row] = []
        let infoCount = 4
        var info = [UInt64](repeating: 0, count: infoCount)
        var buffer = [UInt8](repeating: 0, count: 256)
        repeat {
            let count = buffer.count
            let id = try Self.checked(r6_row(handle, UInt64(rows.count), &info, infoCount, &buffer, count))
            guard id != 0, let depth = Int(exactly: info[1]), let length = Int(exactly: info[2]),
                  let rawStyle = Int(exactly: info[3]), let style = RowStyle(rawValue: rawStyle)
            else { throw CocoaError(.fileReadCorruptFile) }
            if length > count {
                buffer = [UInt8](repeating: 0, count: length)
                continue
            }
            if rows.isEmpty { rows.reserveCapacity(Int(info[0])) }
            let text = String(decoding: buffer.prefix(length), as: UTF8.self)
            var row = Row(id: id, depth: depth, text: text, style: style)
            if style == .code {
                // The row buffer is always at least 256 bytes and language IDs are bounded to 32.
                let size = try Self.checked(r6_row_language(handle, UInt64(rows.count), &buffer, count))
                guard size <= 32 else { throw CocoaError(.fileReadCorruptFile) }
                if size > 0 { row.language = String(decoding: buffer.prefix(Int(size)), as: UTF8.self) }
            }
            rows.append(row)
        } while rows.count < Int(info[0])
        return rows
    }

    func apply(_ op: Edit, _ range: ClosedRange<Int>, _ text: String) throws -> UInt64 {
        guard range.lowerBound >= 0 else { return 0 }
        var string = text
        return try string.withUTF8 {
            try Self.checked(r6_edit(handle, op.rawValue, UInt64(range.lowerBound),
                                     UInt64(range.upperBound), $0.baseAddress, $0.count))
        }
    }

    func place(_ source: Int, _ placement: BranchPlacement, target: Int, copy: Bool) throws -> UInt64 {
        guard source >= 0, target >= 0 else { return 0 }
        return try Self.checked(r6_place_branch(handle, UInt64(source), UInt64(target), placement.rawValue, copy))
    }

    // Both paths use the original coordinates. Blood reserves UInt64.max for rejection.
    static func moveIndex(_ branch: Range<Int>, depth: Int, target: Int, targetEnd: Int,
                          targetDepth: Int, placement: BranchPlacement) throws -> Int? {
        guard ready else { throw CocoaError(.executableRuntimeMismatch) }
        let at = try checked(r6_move_index(UInt64(branch.lowerBound), UInt64(branch.upperBound),
                                           UInt64(depth), UInt64(target), UInt64(targetEnd),
                                           UInt64(targetDepth), placement.rawValue))
        return Int(exactly: at)
    }

    func relocate(source: Int, target: Int, targetEnd: Int, targetDepth: Int,
                  placement: BranchPlacement, copy: Bool) throws -> Int? {
        guard source >= 0, target >= 0, targetEnd > target, targetDepth >= 0 else { return nil }
        let at = try Self.checked(r6_relocate_branch(handle, UInt64(source), UInt64(target), UInt64(targetEnd),
                                                    UInt64(targetDepth), placement.rawValue, copy))
        return Int(exactly: at)
    }

    func data(count: Int) throws -> Data {
        guard count > 0, count <= Int.max / 96 else { throw CocoaError(.fileWriteUnknown) }
        var buffer = Data(count: max(4096, count * 96))
        while true {
            let size = try buffer.withUnsafeMutableBytes { raw in
                try Self.checked(r6_save(handle, raw.bindMemory(to: UInt8.self).baseAddress, raw.count))
            }
            guard let length = Int(exactly: size), length > 0 else { throw CocoaError(.fileWriteUnknown) }
            if length <= buffer.count {
                buffer.count = length
                return buffer
            }
            buffer.count = length
        }
    }
}
