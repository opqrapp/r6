import AppKit

/// These controls fit in the sidebar even at its minimum width of 180 points.
final class FindHeader: NSView {
    weak var find: FindPanel?
    let search = QuickMoveField()
    private let title = NSTextField(labelWithString: "찾기")
    private let count = NSTextField(labelWithString: "")
    private let previous = WorkspaceButton()
    private let next = WorkspaceButton()
    private let close = WorkspaceButton()
    let matchCase = WorkspaceButton()
    let wholeWord = WorkspaceButton()
    let regex = WorkspaceButton()
    let pin = WorkspaceButton()
    let saved = WorkspaceButton()
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        title.font = .r6Font(ofSize: 14, weight: .semibold)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.alignment = .right
        count.textColor = .secondaryLabelColor
        for view in [title, count, search] { addSubview(view) }
        func prepare(_ button: WorkspaceButton, _ label: String, _ action: Selector, _ symbol: String? = nil) {
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            if let symbol {
                button.isBordered = false
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                button.imagePosition = .imageOnly
                button.symbolConfiguration = .init(pointSize: 12, weight: .medium)
            }
            addSubview(button)
        }
        prepare(previous, "이전 결과", #selector(move), "chevron.up")
        prepare(next, "다음 결과", #selector(move), "chevron.down")
        prepare(close, "찾기 닫기", #selector(cancel), "xmark")
        prepare(pin, "검색 결과 고정", #selector(togglePin), "pin")
        prepare(saved, "고정한 검색", #selector(showPins), "list.bullet")
        prepare(matchCase, "대소문자 구분", #selector(toggleOption))
        prepare(wholeWord, "단어 단위 일치", #selector(toggleOption))
        prepare(regex, "정규식 사용 · ^와 $는 줄의 시작과 끝", #selector(toggleOption))
        for button in [matchCase, wholeWord, regex] {
            button.setButtonType(.pushOnPushOff)
            button.bezelStyle = .accessoryBarAction
            button.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        }
        matchCase.title = "Aa"
        wholeWord.attributedTitle = NSAttributedString(string: "ab", attributes: [
            .underlineStyle: NSUnderlineStyle.single.rawValue, .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        ])
        regex.title = ".*"
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width
        title.frame = NSRect(x: 12, y: 11, width: 32, height: 20)
        count.frame = NSRect(x: 44, y: 14, width: max(0, width - 124), height: 16)
        previous.frame = NSRect(x: width - 77, y: 8, width: 23, height: 24)
        next.frame = NSRect(x: width - 54, y: 8, width: 23, height: 24)
        close.frame = NSRect(x: width - 31, y: 8, width: 23, height: 24)
        search.frame = NSRect(x: 10, y: 39, width: max(0, width - 20), height: 26)
        matchCase.frame = NSRect(x: 9, y: 69, width: 34, height: 24)
        wholeWord.frame = NSRect(x: 44, y: 69, width: 34, height: 24)
        regex.frame = NSRect(x: 79, y: 69, width: 34, height: 24)
        pin.frame = NSRect(x: width - 61, y: 69, width: 24, height: 24)
        saved.frame = NSRect(x: width - 35, y: 69, width: 24, height: 24)
    }

    func render(hasQuery: Bool, position: Int, total: Int, more: Bool, canPin: Bool, pinned: Bool, hasPins: Bool) {
        count.isHidden = !hasQuery
        count.stringValue = "\(position)/\(total)" + (more ? "+" : "")
        count.toolTip = count.stringValue
        count.setAccessibilityLabel("검색 결과 \(count.stringValue)")
        previous.isEnabled = position > 1
        next.isEnabled = position < total || more
        pin.isEnabled = pinned || canPin
        pin.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pin.contentTintColor = pinned ? .controlAccentColor : .labelColor
        pin.toolTip = pinned ? "검색 결과 고정 해제" : "검색 결과 고정"
        pin.setAccessibilityLabel(pin.toolTip)
        saved.isEnabled = hasPins
    }

    var options: FindOptions {
        get { FindOptions(matchCase: matchCase.state == .on, wholeWord: wholeWord.state == .on, regex: regex.state == .on) }
        set {
            matchCase.state = newValue.matchCase ? .on : .off
            wholeWord.state = newValue.wholeWord ? .on : .off
            regex.state = newValue.regex ? .on : .off
        }
    }

    @objc private func move(_ sender: NSButton) { find?.step(sender === previous ? -1 : 1) }
    @objc private func cancel() { find?.panel?.cancel() }

    @objc private func toggleOption() {
        find?.queryChanged()
        window?.makeFirstResponder(search)
    }

    @objc private func togglePin() {
        find?.togglePin()
        window?.makeFirstResponder(search)
    }

    @objc private func showPins() {
        guard let find else { return }
        let menu = NSMenu.r6Menu(title: "고정한 검색")
        for (index, pin) in find.pins.enumerated() {
            var attributes = [String]()
            if pin.options.matchCase { attributes.append("Aa") }
            if pin.options.wholeWord { attributes.append("단어") }
            if pin.options.regex { attributes.append(".*") }
            let title = (attributes + [pin.query]).joined(separator: "  ")
            let item = menu.addItem(withTitle: title, action: #selector(restore), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = find.pinIndex == index ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: saved.bounds.maxY), in: saved)
    }

    @objc private func restore(_ sender: NSMenuItem) { find?.restorePin(at: sender.tag) }
}
