import AppKit

/// The preview only replaces the attachment attribute in this pane. The document token never changes mid-drag.
@MainActor
final class ImageResize {
    let index: Int
    let part: WorkspacePart
    let original: ImageAttachment
    let startWidth: Int
    let origin: CGFloat
    private(set) var current: ImageAttachment
    private(set) var width: Int

    init(index: Int, part: WorkspacePart, original: ImageAttachment, width: Int, origin: CGFloat) {
        assert(index >= 0 && part.type == .image && (48...480).contains(width))
        self.index = index
        self.part = part
        self.original = original
        self.current = original
        self.startWidth = width
        self.width = width
        self.origin = origin
    }

    func move(to x: CGFloat, maximum: Int, in storage: NSTextStorage) {
        let delta = x - origin
        guard width != startWidth || abs(delta) >= 3 else { return }
        let next = ImageControlLayout.resizedWidth(from: startWidth, delta: delta, maximum: maximum)
        guard next != width else { return }
        width = next
        current = next == startWidth ? original : original.preview(width: next)
        storage.addAttribute(.attachment, value: current, range: NSRange(location: index, length: 1))
        assert((48...maximum).contains(width))
    }
}

extension OutlineEditor {
    func clickImage(at hit: Int, part: WorkspacePart, event: NSEvent) {
        let target = NSRange(location: hit, length: 1)
        guard let range = finishComposition(mapping: target), range.length == 1,
              currentImage(at: range.location, part: part) else { return }
        let index = range.location
        if event.clickCount == 2 {
            openImage(at: index, part: part)
            return
        }
        stopMotion()
        cancelCaretClick()
        let point = convert(event.locationInWindow, from: nil)
        updateImageControls(hover: (index, part), pointer: point)
        if let tools = imageControls, tools.index == index, tools.grip.contains(point),
           canChangeImage, let image = imageAttachment(at: index), let frame = attachmentFrame(at: index),
           (48...480).contains(frame.width), window?.firstResponder === self {
            selectionTools?.dismiss()
            imageResize = ImageResize(index: index, part: part, original: image,
                                      width: Int(frame.width.rounded()), origin: event.locationInWindow.x)
            tools.position(in: self, image: frame)
            return
        }
        isOutlineMode = false
        setSelectedRange(range)
        updateImageControls()
    }

    func dragImage(to x: CGFloat) {
        guard let drag = imageResize else { return }
        let maximum = maximumImageWidth(at: drag.index)
        guard canChangeImage, window?.firstResponder === self, let storage = textStorage,
              maximum > 48, imageAttachment(at: drag.index) === drag.current else {
            cancelImageResize()
            return
        }
        let old = drag.width
        drag.move(to: x, maximum: maximum, in: storage)
        guard imageResize === drag else { return }
        if drag.width != old { textLayoutManager?.textViewportLayoutController.layoutViewport() }
        guard let rect = attachmentFrame(at: drag.index), visibleRect.intersects(rect) else {
            cancelImageResize()
            return
        }
        imageControls?.position(in: self, image: rect)
    }

    func finishImageResize(at x: CGFloat) {
        dragImage(to: x)
        guard let drag = imageResize else { return }
        cancelImageResize()
        guard drag.width != drag.startWidth else { return }
        var updated = drag.part
        updated.width = drag.width
        do { try updateImage(at: drag.index, original: drag.part, updated: updated) }
        catch { warn(error.localizedDescription) }
    }

    @discardableResult
    func cancelImageResize() -> Bool {
        guard let drag = imageResize else { return false }
        imageResize = nil
        imageControls = nil
        if drag.current !== drag.original, imageAttachment(at: drag.index) === drag.current {
            textStorage?.addAttribute(.attachment, value: drag.original, range: NSRange(location: drag.index, length: 1))
        }
        selectionTools?.schedule()
        window?.invalidateCursorRects(for: self)
        return true
    }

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
