import Foundation

extension DesktopService {
    private struct AttachmentEdit: Decodable {
        let session: UInt64
        let start: Int
        let scalar: UInt32
        let op: UInt64
        let value: String
    }

    private struct DisplayFields: Decodable {
        let name, width, caption: String

        func apply(to part: inout WorkspacePart) throws {
            let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let requested = width.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { throw WorkspaceIssue("표시 이름을 입력하세요.") }
            guard ![name, width, caption].contains(where: { $0.contains(where: \.isNewline) || $0.utf8.contains(0) })
            else { throw WorkspaceIssue("한 줄로 입력하세요.") }
            guard requested.isEmpty || (48...480).contains(Int(requested) ?? 0) else {
                throw WorkspaceIssue("너비는 48~480pt입니다.")
            }
            part.name = label
            part.width = Int(requested)
            part.caption = caption.isEmpty ? nil : caption
        }
    }

    // Identical parts share an immutable token. Replacing exactly one UTF-16
    // unit preserves the other occurrences and keeps the old value undoable.
    func editAttachment(_ bytes: Data, document: DesktopDocument, source: WorkspaceEntry,
                        row: UInt64, store: WorkspaceStore) throws -> Data {
        let edit = try JSONDecoder().decode(AttachmentEdit.self, from: bytes)
        let outline = try Outline(data: document.bytes)
        guard edit.session != 0, document.session == edit.session,
              let index = outline.rows.firstIndex(where: { $0.id == row }),
              (0xe000...0xf8ff).contains(edit.scalar), let scalar = Unicode.Scalar(edit.scalar),
              var part = document.content.parts(in: String(scalar)).first else {
            throw WorkspaceStoreError.missingAsset
        }
        if part.type == .link {
            let main = try requireStore()
            guard let fileID = part.fileID, try !WorkspaceStore.hasDocumentScope(main.db),
                  try main.entries().contains(where: { $0.id == fileID && $0.kind == .file })
            else { throw WorkspaceStoreError.missingAsset }
        } else {
            guard part.assetID != nil, [.audio, .file, .image].contains(part.type) else {
                throw WorkspaceStoreError.missingAsset
            }
        }
        let text = outline.rows[index].text as NSString
        guard (0..<text.length).contains(edit.start), text.character(at: edit.start) == edit.scalar else {
            throw WorkspaceIssue("첨부가 바뀌었습니다.")
        }
        let original = part
        let value = edit.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains(where: \.isNewline), !value.utf8.contains(0) else {
            throw WorkspaceIssue("한 줄로 입력하세요.")
        }
        switch edit.op {
        case 620:
            let fields = try JSONDecoder().decode(DisplayFields.self, from: Data(value.utf8))
            try fields.apply(to: &part)
        case 295:
            guard value.isEmpty || (48...480).contains(Int(value) ?? 0) else {
                throw WorkspaceIssue("너비는 48~480pt입니다.")
            }
            part.width = Int(value)
        case 296: part.caption = value.isEmpty ? nil : value
        case 297:
            guard !value.isEmpty else { throw WorkspaceIssue("표시 이름을 입력하세요.") }
            part.name = value
        default: throw WorkspaceStoreError.invalidEntry
        }
        guard part != original else { return Data() }
        let replacement = try document.content.encode([part])
        guard replacement.utf16.count == 1 else { throw WorkspaceStoreError.invalidRows }
        let runs = outline.rows[index].runs
        let range = NSRange(location: edit.start, length: 1)
        try outline.setText(text.replacingCharacters(in: range, with: replacement), at: index, replacing: range)
        try outline.setRuns(runs, at: index)
        try document.save(outline.data(), id: source.id, in: store)
        if source.isPrivateEntry { privateSpace?.privateSync.wake() }
        return Data(replacement.utf8)
    }
}
