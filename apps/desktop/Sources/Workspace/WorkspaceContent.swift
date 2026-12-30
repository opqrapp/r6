import Foundation
#if !R6_BLOOD_DESKTOP
import AppKit
#endif

// Blood edits one UTF-16 unit per attachment. TextKit sees an attributed U+FFFC
// at that position. Only the typed parts, never these local tokens, reach SQLite.
@MainActor
final class WorkspaceContent {
    var ids = WorkspaceIDs()
    private var originals: [UInt64: (text: String, parts: [WorkspacePart])] = [:]
    private var tokens: [Data: Unicode.Scalar] = [:]
    private let encoder = JSONEncoder()
    private var symbols: [Unicode.Scalar: WorkspacePart] = [:]
    private var plain: [Unicode.Scalar: Unicode.Scalar] = [:]
    private var next: UInt32 = 0xe000
    nonisolated private static let reserved: ClosedRange<UInt32> = 0xe000...0xf8ff
    #if !R6_BLOOD_DESKTOP
    private static let token = NSAttributedString.Key("com.opqrapp.r6.part")
    private let attachments = NSCache<NSNumber, NSTextAttachment>()
    #endif
    var pageTitles: [String: String] = [:]
    var hasAttachments: Bool { !tokens.isEmpty }

    var privateAssetIDs: Set<String> { Set(symbols.values.compactMap(\.assetID)) }

    func remapPrivateAssets(_ ids: [String: String]) {
        guard !ids.isEmpty else { return }
        symbols = symbols.mapValues { $0.remappingAsset(ids) }
        originals = originals.mapValues { ($0.text, $0.parts.map { $0.remappingAsset(ids) }) }
        var remapped = [Data: Unicode.Scalar]()
        for (key, token) in tokens {
            guard let part = symbols[token] else { continue }
            // Only the asset ID changed. Keep the same in-text token for undo and hit testing.
            remapped[(try? encoder.encode(part)) ?? key] = token
        }
        tokens = remapped
        #if !R6_BLOOD_DESKTOP
        attachments.removeAllObjects()
        #endif
    }

    init() {
        // Encoded parts double as lookup keys, including before the first load.
        encoder.outputFormatting = .sortedKeys
    }

    func load(_ rows: [WorkspaceRow]) throws -> Outline {
        var seen = Set<String>(minimumCapacity: rows.count)
        ids.reserveCapacity(rows.count)
        let preorder = try rows.enumerated().map { index, row in
            guard !row.id.isEmpty, seen.insert(row.id).inserted else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let id = UInt64(rows.index(after: index))
            ids[id] = row.id
            var parts = row.content
            let header = parts.first?.type == .style ? parts.removeFirst() : nil
            let style = try header?.validatedStyle() ?? .normal
            let text = try encode(parts)
            // Keep original boundaries and any metadata even on a single text part.
            if parts.count != 1 || parts[0] != WorkspacePart(type: .text, text: parts[0].text) {
                originals[id] = (text, parts)
            }
            if style == .code, text.unicodeScalars.contains("\u{2028}") { throw CocoaError(.fileReadCorruptFile) }
            let body = style == .code ? text.replacingOccurrences(of: "\n", with: "\u{2028}") : text
            return Row(id: id, depth: row.depth, text: body, style: style, language: header?.language,
                       runs: parts.inlineRuns)
        }
        #if !R6_BLOOD_DESKTOP
        attachments.countLimit = 128
        #endif
        return try Outline(preorder: preorder)
    }

    // Undo can restore the Blood allocator too. Only inherit IDs from live rows.
    func updateIDs(_ rows: OutlineRows) {
        // Moves and style changes can share the same ID map with undo.
        if rows.count == ids.count, rows.allSatisfy({ ids[$0.id] != nil }) { return }
        var result = WorkspaceIDs()
        result.reserveCapacity(rows.count)
        for row in rows { result[row.id] = ids[row.id] ?? UUID().uuidString }
        ids = result
    }

    // Only value types cross to the autosave worker. AppKit attachments stay on the main actor.
    struct Export: Sendable {
        let ids: WorkspaceIDs
        let originals: [UInt64: (text: String, parts: [WorkspacePart])]
        let symbols: [Unicode.Scalar: WorkspacePart]

        func row(_ source: Row) throws -> WorkspaceRow {
            guard let id = ids[source.id] else { throw CocoaError(.fileWriteUnknown) }
            let text = source.storedText
            if let original = originals[source.id], sameUTF8(original.text, text) {
                return WorkspaceRow(id: id, row: source, parts: original.parts)
            }
            return WorkspaceRow(id: id, row: source, parts: WorkspaceContent.parts(in: text, symbols: symbols))
        }

        func rows(_ source: some Collection<Row>) throws -> [WorkspaceRow] {
            try source.map(row)
        }
    }

    var export: Export { Export(ids: ids, originals: originals, symbols: symbols) }

    func rows(_ source: some Collection<Row>) throws -> [WorkspaceRow] {
        try export.rows(source)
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
    private func allocatingTokens<T>(_ encode: () throws -> T) rethrows -> T {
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

    nonisolated private static func containsReservedScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { Self.reserved.contains($0.value) }
    }

    private func encodeText(_ text: String) throws -> String {
        guard Self.containsReservedScalar(text) else { return text }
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

    func withPageLink(to id: String, insert: (String) throws -> Void) throws {
        try allocatingTokens {
            let token = try encodeParts([.init(type: .link, fileID: id, name: "새 페이지")])
            assert(token.utf16.count == 1)
            try insert(token)
        }
    }

    private func encodeParts(_ content: [WorkspacePart]) throws -> String {
        var text = ""
        for part in content {
            guard part.validInlineStyle, part.type != .style, part.style == nil, part.language == nil else {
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
        Self.parts(in: text, symbols: symbols)
    }

    nonisolated private static func parts(in text: String, symbols: [Unicode.Scalar: WorkspacePart]) -> [WorkspacePart] {
        if symbols.isEmpty || !containsReservedScalar(text) { return [.init(type: .text, text: text)] }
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
}

#if !R6_BLOOD_DESKTOP
extension WorkspaceContent {
    func decorate(_ body: NSMutableAttributedString, resolve: ((String) -> URL?)?) {
        guard !symbols.isEmpty else { return }
        let source = body.string
        var offset = 0
        for scalar in source.unicodeScalars {
            defer { offset += scalar.utf16.count }
            guard Self.reserved.contains(scalar.value), let part = symbols[scalar] else { continue }
            let range = NSRange(location: offset, length: 1)
            if part.type == .text {
                if let value = part.text { body.replaceCharacters(in: range, with: value) }
                continue
            }
            let key = NSNumber(value: scalar.value)
            let attachment = attachments.object(forKey: key)
                ?? part.attachment(resolve: resolve, pageTitle: pageTitle(for: part))
            attachments.setObject(attachment, forKey: key)
            body.replaceCharacters(in: range, with: "\u{fffc}")
            body.addAttributes([.attachment: attachment, .cursor: NSCursor.pointingHand, Self.token: key], range: range)
        }
    }

    func pageTitle(for part: WorkspacePart) -> String? {
        guard part.type == .link, let id = part.fileID else { return nil }
        return pageTitles[id]
    }

    // A rename changes only the attachment image. Keep the saved token, selection and undo stack intact.
    func refreshPageTitles(_ names: [String: String], in storages: [NSTextStorage]) {
        let previous = pageTitles
        pageTitles = names
        var updates: [NSNumber: NSTextAttachment] = [:]
        for (scalar, part) in symbols where part.type == .link {
            guard let id = part.fileID, previous[id] != names[id] else { continue }
            let key = NSNumber(value: scalar.value)
            let attachment = part.attachment(resolve: nil, pageTitle: names[id])
            attachments.setObject(attachment, forKey: key)
            updates[key] = attachment
        }
        guard !updates.isEmpty else { return }
        for storage in storages {
            storage.beginEditing()
            let all = NSRange(location: 0, length: storage.length)
            storage.enumerateAttribute(.attachment, in: all) { current, range, _ in
                guard current != nil,
                      let key = storage.attribute(Self.token, at: range.location, effectiveRange: nil) as? NSNumber,
                      let attachment = updates[key] else { return }
                storage.addAttribute(.attachment, value: attachment, range: range)
            }
            storage.endEditing()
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
            let label = pageTitle(for: part) ?? part.name ?? "첨부"
            let name = label.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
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

extension OutlineEditor {
    func refreshPageTitles(_ names: [String: String]) {
        // Split views share one token table but each owns its text storage.
        let editors = documentSession?.editors ?? [self]
        workspace?.refreshPageTitles(names, in: editors.compactMap(\.textStorage))
    }
}
#endif
