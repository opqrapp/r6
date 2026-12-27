import AppKit
import ImageIO

@MainActor
extension WorkspacePart {
    private func thumbnail(_ resolve: ((String) -> URL?)?) -> NSImage? {
        guard type == .image, let assetID, let url = resolve?(assetID),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 960]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    private func pageLink(_ title: String) -> NSTextAttachment {
        let symbol = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.linkColor]))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let label = NSAttributedString(string: title, attributes: [
            .font: NSFont.r6Font(ofSize: 17, weight: .medium),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .paragraphStyle: style
        ])
        let bounds = NSRect(x: 0, y: -5, width: min(250, ceil(label.size().width) + 23), height: 24)
        let image = NSImage(size: bounds.size, flipped: false) { rect in
            symbol?.draw(in: NSRect(x: 0, y: 4, width: 16, height: 16))
            label.draw(in: NSRect(x: 21, y: 1, width: rect.width - 21, height: 22))
            return true
        }
        image.accessibilityDescription = "페이지 열기 · " + title
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = bounds
        return attachment
    }

    func attachment(resolve: ((String) -> URL?)?, pageTitle: String? = nil) -> NSTextAttachment {
        if let pageTitle { return pageLink(pageTitle) }
        let icon = switch type {
        case .image: "photo"
        case .audio: "waveform"
        case .link: "link"
        default: "doc"
        }
        let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))
        let preview = thumbnail(resolve)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let label = NSAttributedString(string: caption ?? name ?? "첨부",
                                       attributes: [.font: NSFont.r6Font(ofSize: 13, weight: .medium),
                                                    .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        let size = preview?.size ?? .zero
        let natural = preview == nil ? min(250, ceil(label.size().width) + 36) : 190
        let w = min(480, max(48, width.map(CGFloat.init) ?? natural))
        let h = size.width > 0 ? max(1, min(220, w * size.height / size.width)) : 0
        let bounds = NSRect(x: 0, y: -5, width: w, height: h + 24)
        let image = NSImage(size: bounds.size, flipped: false) { rect in
            NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
            let shape = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            shape.fill()
            shape.addClip()
            if let preview, size.height > 0 {
                let actualWidth = min(w, h * size.width / size.height)
                preview.draw(in: NSRect(x: (w - actualWidth) / 2, y: 24, width: actualWidth, height: h))
            }
            symbol?.draw(in: NSRect(x: 6, y: 5, width: 14, height: 14))
            label.draw(in: NSRect(x: 24, y: 3, width: w - 30, height: 18))
            return true
        }
        image.accessibilityDescription = [name, caption].compactMap { $0 }.joined(separator: " · ")
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = bounds
        return attachment
    }

    func editDisplay() -> WorkspacePart? {
        let alert = NSAlert()
        alert.messageText = "첨부 표시 설정"
        alert.informativeText = "이 위치의 표시만 변경합니다. 너비는 48~480pt로 입력하거나 비워 두세요."
        let nameField = NSTextField(string: name ?? "")
        let widthField = NSTextField(string: width.map(String.init) ?? "")
        let captionField = NSTextField(string: caption ?? "")
        for field in [nameField, widthField, captionField] { field.font = .r6Font() }
        let grid = NSGridView(views: [[NSTextField.r6Label("표시 이름"), nameField],
                                      [NSTextField.r6Label("너비"), widthField],
                                      [NSTextField.r6Label("설명"), captionField]])
        grid.column(at: 1).width = 235
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: "적용")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = nameField
        while alert.runModal() == .alertFirstButtonReturn {
            let value = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let requested = Int(widthField.stringValue)
            guard !value.isEmpty, widthField.stringValue.isEmpty || (48...480).contains(requested ?? 0) else {
                alert.informativeText = "표시 이름을 입력하고 너비를 48~480 사이의 정수로 지정하거나 비워 두세요."
                continue
            }
            var updated = self
            updated.name = value
            updated.width = requested
            updated.caption = captionField.stringValue.isEmpty ? nil : captionField.stringValue
            return updated
        }
        return nil
    }
}
