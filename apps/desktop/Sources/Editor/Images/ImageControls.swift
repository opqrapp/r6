import AppKit

/// The editor owns the drag. Only the three actions intercept events above the text.
final class ImageControls: NSView {
    let index: Int
    let part: WorkspacePart
    private(set) var grip = NSRect.null
    private(set) var toolbar = NSRect.null
    private let bar = SelectionFormatSurface(frame: .zero)
    private let open = SelectionFormatButton("image.open", "크게 보기", "plus.magnifyingglass")
    private let caption = SelectionFormatButton("image.caption", "설명 편집", "captions.bubble")
    private let more = SelectionFormatButton("image.more", "더보기", "ellipsis")
    private var picture = NSRect.zero
    private var selected = false
    private var measurement: String?

    override var isFlipped: Bool { true }

    init(editor: OutlineEditor, index: Int, part: WorkspacePart) {
        self.index = index
        self.part = part
        super.init(frame: .zero)
        bar.layer?.cornerRadius = 8
        addSubview(bar)
        for button in [open, caption, more] { bar.addSubview(button) }
        open.invoke = { [weak self] in
            self?.perform { $0.openImage(at: index, part: part) }
        }
        caption.invoke = { [weak self] in
            self?.perform { $0.editImageCaption(at: index, part: part) }
        }
        more.invoke = { [weak self] in
            self?.perform { editor in
                let menu = editor.imageMenu(at: index, part: part)
                guard let self else { return }
                menu.popUp(positioning: nil, at: NSPoint(x: self.toolbar.minX, y: self.toolbar.maxY + 2), in: editor)
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(deactivate),
                                               name: NSWindow.didResignKeyNotification, object: editor.window)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func deactivate() {
        (superview as? OutlineEditor)?.clearImageControls()
    }

    private func perform(_ action: (OutlineEditor) -> Void) {
        guard let editor = superview as? OutlineEditor else { return }
        editor.activateClickedPane()
        guard editor.imageControls === self, editor.currentImage(at: index, part: part) else { return }
        editor.onFindInteraction?()
        editor.presence?.interact()
        action(editor)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard toolbar.contains(point), let hit = super.hitTest(point), hit !== self else { return nil }
        return hit
    }

    func position(in editor: OutlineEditor, image: NSRect) {
        let visible = editor.visibleRect
        let pixels = NSRect(x: image.minX, y: image.minY, width: image.width,
                            height: max(0, image.height - ImageAttachment.labelHeight))
        let clipped = pixels.intersection(visible)
        guard !clipped.isEmpty else {
            isHidden = true
            grip = .null
            toolbar = .null
            return
        }
        isHidden = false
        // An inactive split can become the active pane on the very first handle click.
        let editing = editor.isEditable && !editor.isPreparingImagePaste
        let maximum = editor.maximumImageWidth(at: index)
        let active = editor.imageResize
        let line = editor.lines[editor.line(at: index)]
        let end = index - line.start == editor.outline.rows[line.row].text.utf16.count - 1
        let layout = ImageControlLayout(pixels: pixels, visible: visible, endOfRow: end,
                                        editing: editing, resizable: maximum > 48)
        grip = layout.grip
        let limited = editor.imageAttachment(at: index)?.heightLimited == true
        let zoomTip = limited ? "높이에 맞춰 표시 중 · 크게 보기" : "크게 보기"
        if open.toolTip != zoomTip { open.toolTip = zoomTip }
        let shown = Int(image.width.rounded())
        let widthTip = part.width.map { $0 > shown ? " · 설정 \($0)pt · 현재 \(shown)pt" : "" } ?? ""
        let menuTip = "더보기" + widthTip
        if more.toolTip != menuTip { more.toolTip = menuTip }
        selected = editor.selectedImageIndex == index
        measurement = active.map { "\($0.width)pt" }
        if let active, active.width == maximum, active.original.maximumWidth == maximum, maximum < 480 {
            measurement = "\(maximum)pt · 높이 제한"
        }
        toolbar = active == nil ? layout.toolbar : .null
        bar.isHidden = toolbar.isNull
        // The width readout can extend beyond a very small attachment.
        var area = image.insetBy(dx: -2, dy: -2).union(toolbar)
        if active != nil && !grip.isNull { area = area.union(grip.insetBy(dx: -130, dy: -18).intersection(visible)) }
        if frame != area { frame = area }
        picture = image.offsetBy(dx: -area.minX, dy: -area.minY)
        if !bar.isHidden {
            bar.frame = toolbar.offsetBy(dx: -area.minX, dy: -area.minY)
            open.isHidden = layout.compact
            caption.isHidden = layout.compact || !editing
            var left: CGFloat = layout.compact ? 0 : 2
            for button in [open, caption, more] where !button.isHidden {
                button.frame = NSRect(x: left, y: layout.compact ? 0 : 2, width: 28, height: 28)
                left += 28
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NSColor.controlAccentColor.setStroke()
            let border = NSBezierPath(roundedRect: picture, xRadius: 6, yRadius: 6)
            border.lineWidth = 2
            border.stroke()
        }
        guard !grip.isNull else { return }
        let middle = NSPoint(x: grip.midX - frame.minX, y: grip.midY - frame.minY)
        let h = min(grip.height, 34)
        let handle = NSBezierPath(roundedRect: NSRect(x: middle.x - 3, y: middle.y - h / 2,
                                                       width: 6, height: h), xRadius: 3, yRadius: 3)
        (selected || measurement != nil ? NSColor.controlAccentColor : SelectionFormatSurface.fill).setFill()
        handle.fill()
        NSColor.white.setStroke()
        handle.lineWidth = 1.2
        handle.stroke()
        guard let measurement else { return }
        let text = NSAttributedString(string: measurement, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let x = max(visibleRect.minX, middle.x - size.width - 30)
        let label = NSRect(x: x, y: middle.y - 12, width: size.width + 16, height: 24)
        SelectionFormatSurface.fill.setFill()
        NSBezierPath(roundedRect: label, xRadius: 6, yRadius: 6).fill()
        text.draw(at: NSPoint(x: label.minX + 8, y: label.midY - size.height / 2))
    }
}

extension OutlineEditor {
    var selectedImageIndex: Int? {
        let range = selectedRange()
        guard range.length == 1, !isOutlineMode, selectedRanges.count == 1, canFollow,
              let storage = textStorage, workspace?.part(in: storage, at: range.location)?.type == .image else { return nil }
        return range.location
    }

    @objc func imageSelectionChanged() {
        guard imageResize == nil, imageControls != nil || selectedImageIndex != nil else { return }
        window?.invalidateCursorRects(for: self)
    }

    func clearImageControls() {
        if !cancelImageResize(), imageControls != nil { imageControls = nil }
    }

    func updateImageControls(hover: (Int, WorkspacePart)? = nil, pointer: NSPoint? = nil) {
        guard imageResize == nil, workspace?.hasAttachments == true else { return }
        guard canFollow, inlinePanel == nil, selectionTools?.trackingSelection != true,
              let storage = textStorage else { clearImageControls(); return }
        let overTools = imageControls.flatMap { controls -> Int? in
            guard let pointer, !controls.isHidden, !controls.toolbar.isNull,
                  controls.toolbar.insetBy(dx: -4, dy: -4).contains(pointer) else { return nil }
            return controls.index
        }
        let selected = window?.firstResponder === self ? selectedImageIndex : nil
        guard let index = hover?.1.type == .image ? hover?.0 : (overTools ?? selected),
              let part = workspace?.part(in: storage, at: index), imageAttachment(at: index) != nil,
              let image = attachmentFrame(at: index), visibleRect.intersects(image) else {
            clearImageControls()
            return
        }
        if imageControls?.index != index || imageControls?.part != part {
            let controls = ImageControls(editor: self, index: index, part: part)
            imageControls = controls
            addSubview(controls, positioned: .above, relativeTo: nil)
        }
        imageControls?.position(in: self, image: image)
    }
}
