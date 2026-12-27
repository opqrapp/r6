import AppKit

private let plainText = "일반 텍스트"

extension RowLayout {
    nonisolated static let codeHeaderHeight: CGFloat = 32

    private var languageLabel: NSAttributedString {
        let title = language.map { id in CodeSyntax.languages.first { $0.id == id }?.title ?? id }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: title ?? plainText, attributes: [
            .font: NSFont.r6Font(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
        ])
    }

    var languageButton: CGRect? {
        guard controls.style == .code else { return nil }
        let x = contentLeft + 8
        let available = (codeCopyButton?.minX ?? right) - x - 4
        guard available >= 44 else { return nil }
        return CGRect(x: x, y: top + 4, width: min(available, ceil(languageLabel.size().width) + 30), height: 26)
    }

    func drawLanguage() {
        guard let button = languageButton else { return }
        let label = languageLabel
        let size = label.size()
        label.draw(in: CGRect(x: button.minX + 6, y: button.midY - size.height / 2,
                              width: button.width - 24, height: ceil(size.height)))
        let x = button.maxX - 10, y = button.midY
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: x - 3, y: y - 1))
        arrow.line(to: CGPoint(x: x, y: y + 2))
        arrow.line(to: CGPoint(x: x + 3, y: y - 1))
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.lineWidth = 1.4
        NSColor.secondaryLabelColor.setStroke()
        arrow.stroke()
    }
}

extension OutlineEditor {
    private struct LanguageChoice {
        let rowID: UInt64
        let language: String?
    }

    func languageMenu(for id: UInt64) -> NSMenu? {
        guard isEditable, let index = outline.rows.index(ofID: id) else { return nil }
        let row = outline.rows[index]
        guard row.style == .code else { return nil }
        let menu = NSMenu.r6Menu(title: "코드 언어")
        menu.autoenablesItems = false
        func add(_ language: String?, _ title: String) {
            let item = menu.addItem(withTitle: title, action: #selector(chooseLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = LanguageChoice(rowID: id, language: language)
            item.state = row.language == language ? .on : .off
        }
        add(nil, plainText)
        if let language = row.language, !CodeSyntax.languages.contains(where: { $0.id == language }) {
            add(language, "\(language) (미지원)")
        }
        menu.addItem(.separator())
        for language in CodeSyntax.languages { add(language.id, language.title) }
        return menu
    }

    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        finishComposition()
        guard isEditable, let choice = sender.representedObject as? LanguageChoice,
              let index = outline.rows.index(ofID: choice.rowID),
              outline.rows[index].style == .code, outline.rows[index].language != choice.language else { return }
        do {
            let tree = try outline.copying()
            try tree.setLanguage(choice.language, at: index)
            replaceTree(tree, at: selection(), name: "코드 언어 변경", scrollToCaret: false, contentRow: index)
        } catch {
            presentError(error)
        }
    }
}
