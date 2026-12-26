import AppKit

extension RowLayout {
    var codeCopyButton: CGRect? {
        guard controls.style == .code, right - first.minX >= 48 else { return nil }
        return CGRect(x: right - 33, y: top + 4, width: 26, height: 26)
    }

    func drawCodeBlock() {
        let rect = CGRect(x: contentLeft, y: top, width: max(0, right - contentLeft), height: bottom - top)
        NSColor.labelColor.withAlphaComponent(0.065).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        drawLanguage()
        guard let button = codeCopyButton,
              let icon = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "코드 복사")?
                .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])) else { return }
        icon.draw(in: button.insetBy(dx: 6, dy: 5), from: .zero, operation: .sourceOver, fraction: 1,
                  respectFlipped: true, hints: nil)
    }
}

extension OutlineEditor {
    func copyCode(id: UInt64) {
        guard let row = outline.rows.first(where: { $0.id == id }), row.style == .code else { return }
        let text = workspace?.parts(in: row.storedText).map { $0.text ?? "[\($0.name ?? "첨부")]" }.joined()
            ?? row.storedText
        let board = editingPasteboard
        board.clearContents()
        if board.setString(text, forType: .string) {
            warn("코드를 복사했습니다.")
        }
    }
}
