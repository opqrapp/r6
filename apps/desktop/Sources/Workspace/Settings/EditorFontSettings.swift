import AppKit

final class EditorFontSettings: NSView {
    let family = NSPopUpButton()
    let decrease = WorkspaceButton("−")
    let pointSize = NSTextField.r6Label("")
    let increase = WorkspaceButton("+")
    let reset = WorkspaceButton("기본값으로")

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 104))
        let familyLabel = NSTextField.r6Label("서체")
        familyLabel.frame = NSRect(x: 0, y: 5, width: 74, height: 18)
        family.frame = NSRect(x: 80, y: 0, width: 180, height: 28)
        family.setAccessibilityLabel(familyLabel.stringValue)
        family.font = .r6Font()
        family.autoenablesItems = false
        family.lineBreakMode = .byTruncatingTail
        family.addItem(withTitle: "\(AppChannel.productName) 기본")
        family.menu?.addItem(.separator())
        for name in EditorFont.families {
            family.addItem(withTitle: name)
            family.lastItem?.representedObject = name
        }
        family.target = self
        family.action = #selector(changeFamily)

        let sizeLabel = NSTextField.r6Label("본문 크기")
        sizeLabel.frame = NSRect(x: 0, y: 43, width: 74, height: 18)
        decrease.frame = NSRect(x: 80, y: 37, width: 50, height: 30)
        decrease.setAccessibilityLabel("본문 크기 줄이기")
        pointSize.frame = NSRect(x: 130, y: 43, width: 80, height: 18)
        pointSize.alignment = .center
        increase.frame = NSRect(x: 210, y: 37, width: 50, height: 30)
        increase.setAccessibilityLabel("본문 크기 키우기")
        for button in [decrease, increase] {
            button.target = self
            button.action = #selector(changeSize(_:))
        }
        reset.frame = NSRect(x: 154, y: 74, width: 106, height: 30)
        reset.target = self
        reset.action = #selector(restoreDefault)
        for item in [familyLabel, family, sizeLabel, decrease, pointSize, increase, reset] { addSubview(item) }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: AppSettings.editorFontChanged, object: nil)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func refresh() {
        let font = AppSettings.editorFont
        assert(EditorFont.sizes.contains(font.size))
        let index = font.family.map { family.indexOfItem(withRepresentedObject: $0) } ?? 0
        family.selectItem(at: max(0, index))
        family.toolTip = family.titleOfSelectedItem
        pointSize.stringValue = "\(font.size) pt"
        let focus = window?.firstResponder
        decrease.isEnabled = font.size > EditorFont.sizes.lowerBound
        increase.isEnabled = font.size < EditorFont.sizes.upperBound
        reset.isEnabled = font != EditorFont()
        if focus === decrease && !decrease.isEnabled { window?.makeFirstResponder(increase) }
        if focus === increase && !increase.isEnabled { window?.makeFirstResponder(decrease) }
        if focus === reset && !reset.isEnabled { window?.makeFirstResponder(family) }
    }

    @objc private func changeFamily() {
        guard let item = family.selectedItem, !item.isSeparatorItem else { return }
        AppSettings.editorFont = EditorFont(family: item.representedObject as? String, size: AppSettings.editorFont.size)
    }

    @objc private func changeSize(_ button: NSButton) {
        let font = AppSettings.editorFont
        let size = font.size.advanced(by: button === increase ? 1 : -1)
        guard EditorFont.sizes.contains(size) else { return }
        AppSettings.editorFont = EditorFont(family: font.family, size: size)
    }

    @objc private func restoreDefault() {
        AppSettings.editorFont = EditorFont()
    }
}
