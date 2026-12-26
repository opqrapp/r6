import AppKit

// Blood edits one UTF-16 unit per attachment. TextKit sees an attributed U+FFFC
// at that position. Only the typed parts, never these local tokens, reach SQLite.
@MainActor
final class WorkspaceContent {
    private struct FileRow: Encodable {
        let id: UInt64
        let parent: UInt64
        let text: String
        let style: RowStyle
        let language: String?
    }

    private struct FileBody: Encodable {
        let version = 2
        var rows: [FileRow] = []
    }

    var ids: [UInt64: String] = [:]
    private var originals: [UInt64: (text: String, parts: [WorkspacePart])] = [:]
    private var tokens: [Data: Unicode.Scalar] = [:]
    private let encoder = JSONEncoder()
    private var symbols: [Unicode.Scalar: WorkspacePart] = [:]
    private var plain: [Unicode.Scalar: Unicode.Scalar] = [:]
    private var next: UInt32 = 0xe000
    private static let reserved: ClosedRange<UInt32> = 0xe000...0xf8ff
    private static let token = NSAttributedString.Key("com.opqrapp.r6.part")
    private let attachments = NSCache<NSNumber, NSTextAttachment>()

    init() {
        // Encoded parts double as lookup keys, including before the first load.
        encoder.outputFormatting = .sortedKeys
    }

    func load(_ rows: [WorkspaceRow]) throws -> Outline {
        var path: [UInt64] = []
        var seen = Set<String>()
        var file = FileBody()
        for row in rows {
            guard (0...path.count).contains(row.depth), !row.id.isEmpty, seen.insert(row.id).inserted else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let id = UInt64(file.rows.count) + 1
            ids[id] = row.id
            path.removeLast(path.count - row.depth)
            var parts = row.content
            let header = parts.first?.type == .style ? parts.removeFirst() : nil
            let style = try header?.validatedStyle() ?? .normal
            let text = try encode(parts)
            // Preserve existing part boundaries in unedited rows.
            if parts.count != 1 || parts.first?.type != .text {
                originals[id] = (text, parts)
            }
            file.rows.append(FileRow(id: id, parent: path.last ?? 0, text: text, style: style,
                                     language: header?.language))
            path.append(id)
        }
        attachments.countLimit = 128
        return try Outline(data: JSONEncoder().encode(file))
    }

    // Undo can restore the Blood allocator too. Only inherit IDs from live rows.
    func updateIDs(_ rows: [Row]) {
        var result = [UInt64: String](minimumCapacity: rows.count)
        for row in rows { result[row.id] = ids[row.id] ?? UUID().uuidString }
        ids = result
    }

    func rows(_ source: [Row]) throws -> [WorkspaceRow] {
        try source.map {
            guard let id = ids[$0.id] else { throw CocoaError(.fileWriteUnknown) }
            let text = $0.storedText
            if let original = originals[$0.id], original.text.utf8.elementsEqual(text.utf8) {
                return WorkspaceRow(id: id, row: $0, parts: original.parts)
            }
            return WorkspaceRow(id: id, row: $0, parts: parts(in: text))
        }
    }

    // Tokens remain immutable while old trees and typing groups can be undone.
    private func allocate(_ part: WorkspacePart) throws -> Unicode.Scalar {
        guard Self.reserved.contains(next), let token = Unicode.Scalar(next) else {
            throw WorkspaceIssue("이 문서에서 사용할 수 있는 첨부 문자 수를 초과했습니다.")
        }
        symbols[token] = part
        next += 1
        return token
    }

    // A failed paste must not reserve symbols for parts that were never inserted.
    // Published tokens, including those referenced by undo, always precede the checkpoint.
    private func allocatingTokens(_ encode: () throws -> String) rethrows -> String {
        let checkpoint = next
        do {
            return try encode()
        } catch {
            if next > checkpoint {
                symbols = symbols.filter { $0.key.value < checkpoint }
                tokens = tokens.filter { $0.value.value < checkpoint }
                plain = plain.filter { $0.value.value < checkpoint }
                next = checkpoint
            }
            throw error
        }
    }

    // Private-use characters in the source are text, including a character
    // matching a token already allocated for a file.
    func literal(_ text: String) throws -> String {
        try allocatingTokens { try encodeText(text) }
    }

    private func encodeText(_ text: String) throws -> String {
        guard text.unicodeScalars.contains(where: { Self.reserved.contains($0.value) }) else { return text }
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            guard Self.reserved.contains(scalar.value) else { result.append(scalar); continue }
            if plain[scalar] == nil { plain[scalar] = try allocate(.init(type: .text, text: String(scalar))) }
            result.append(plain[scalar] ?? scalar)
        }
        return String(result)
    }

    func encode(_ content: [WorkspacePart]) throws -> String {
        try allocatingTokens { try encodeParts(content) }
    }

    private func encodeParts(_ content: [WorkspacePart]) throws -> String {
        var text = ""
        for part in content {
            guard part.type != .style, part.style == nil, part.language == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if part.type == .text {
                guard let value = part.text else { throw CocoaError(.fileReadCorruptFile) }
                text += try encodeText(value)
            } else {
                let id = part.type == .link ? part.fileID : part.assetID
                guard id?.isEmpty == false else { throw CocoaError(.fileReadCorruptFile) }
                // Branch duplication can repeat the same attachment thousands of times.
                let key = try encoder.encode(part)
                let token = try tokens[key] ?? allocate(part)
                tokens[key] = token
                text.unicodeScalars.append(token)
            }
        }
        return text
    }

    func parts(in text: String) -> [WorkspacePart] {
        if symbols.isEmpty { return [.init(type: .text, text: text)] }
        var result: [WorkspacePart] = []
        var run = ""
        for scalar in text.unicodeScalars {
            guard let part = symbols[scalar] else { run.unicodeScalars.append(scalar); continue }
            if let value = part.text, part.type == .text { run += value; continue }
            if !run.isEmpty { result.append(.init(type: .text, text: run)); run = "" }
            result.append(part)
        }
        if !run.isEmpty || result.isEmpty { result.append(.init(type: .text, text: run)) }
        return result
    }

    func decorate(_ body: NSMutableAttributedString, resolve: ((String) -> URL?)?) {
        guard !symbols.isEmpty else { return }
        let source = body.string
        var offset = 0
        for scalar in source.unicodeScalars {
            defer { offset += scalar.utf16.count }
            guard let part = symbols[scalar] else { continue }
            let range = NSRange(location: offset, length: 1)
            if part.type == .text {
                if let value = part.text { body.replaceCharacters(in: range, with: value) }
                continue
            }
            let key = NSNumber(value: scalar.value)
            let attachment = attachments.object(forKey: key) ?? part.attachment(resolve: resolve)
            attachments.setObject(attachment, forKey: key)
            body.replaceCharacters(in: range, with: "\u{fffc}")
            body.addAttributes([.attachment: attachment, .cursor: NSCursor.pointingHand, Self.token: key], range: range)
        }
    }

    func part(in storage: NSTextStorage, at index: Int) -> WorkspacePart? {
        guard let scalar = token(in: storage, at: index) else { return nil }
        return symbols[scalar]
    }

    private func token(in storage: NSTextStorage, at index: Int) -> Unicode.Scalar? {
        guard index >= 0, index < storage.length, storage.mutableString.character(at: index) == 0xfffc,
              storage.attribute(.attachment, at: index, effectiveRange: nil) != nil,
              let raw = storage.attribute(Self.token, at: index, effectiveRange: nil) as? NSNumber else { return nil }
        return Unicode.Scalar(raw.uint32Value)
    }

    func source(_ storage: NSTextStorage, range: NSRange) -> String {
        let visible = storage.mutableString.substring(with: range)
        guard !symbols.isEmpty else { return visible }
        var result = String.UnicodeScalarView()
        var offset = range.location
        for scalar in visible.unicodeScalars {
            if scalar.value == 0xfffc, let token = token(in: storage, at: offset) {
                result.append(token)
            } else {
                result.append(plain[scalar] ?? scalar)
            }
            offset += scalar.utf16.count
        }
        return String(result)
    }

    // Only reuse references copied by this process from the same workspace.
    // Other apps and other workspaces receive readable labels.
    private static var copied: (board: NSPasteboard.Name, change: Int, workspace: String, parts: [WorkspacePart])?

    func copy(_ text: String, to board: NSPasteboard, workspace: String?) -> Bool {
        let parts = parts(in: text)
        // In the plain fallback a filename must not create extra outline rows.
        let plain = parts.map { part in
            if let text = part.text { return text }
            let name = (part.name ?? "첨부").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            return "[" + name.joined(separator: " ") + "]"
        }.joined()
        guard board.setString(plain, forType: .string) else { return false }
        Self.copied = nil
        if let workspace, parts.contains(where: { $0.type != .text }) {
            Self.copied = (board.name, board.changeCount, workspace, parts)
        }
        return true
    }

    func pasted(_ text: String, from board: NSPasteboard, workspace: String?) throws -> String {
        if let copied = Self.copied, board.name == copied.board, board.changeCount == copied.change,
           copied.workspace == workspace { return try encode(copied.parts) }
        return try literal(text)
    }
}
