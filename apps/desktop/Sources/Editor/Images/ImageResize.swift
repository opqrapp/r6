import AppKit

extension OutlineEditor {
    // A display edit changes one UTF-16 unit in place, even when the selected text is elsewhere.
    func updateImage(at index: Int, original: WorkspacePart, updated: WorkspacePart) throws {
        guard currentImage(at: index, part: original), isEditable, !isPreparingImagePaste,
              (window?.windowController as? WorkspaceWindow)?.canEdit != false,
              let workspace, updated.type == .image, updated.assetID == original.assetID,
              updated.width.map({ (48...480).contains($0) }) ?? true else {
            throw WorkspaceIssue("이미지나 편집 권한이 바뀌었습니다. 다시 선택하세요.")
        }
        guard updated != original else { return }
        let line = lines[line(at: index)]
        let row = outline.rows[line.row]
        let column = index - line.start
        let text = row.text as NSString
        let range = NSRange(location: column, length: 1)
        guard (0..<text.length).contains(column),
              workspace.parts(in: text.substring(with: range)) == [original] else {
            throw WorkspaceIssue("이미지 위치가 바뀌었습니다.")
        }
        let token = try workspace.encode([updated])
        assert(token.utf16.count == 1)
        let next = try outline.copying()
        try next.setText(text.replacingCharacters(in: range, with: token), at: line.row, replacing: range)
        replaceTree(next, at: selection(), name: "이미지 표시 변경", scrollToCaret: false, contentRow: line.row)
    }
}
