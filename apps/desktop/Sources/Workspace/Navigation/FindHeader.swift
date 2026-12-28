import AppKit

enum FindLayout {
    static let inset: CGFloat = 10
    static let icon: CGFloat = 16
    static let gap: CGFloat = 5
    static let button: CGFloat = 24

    static func row(width: CGFloat, top: CGFloat) -> NSRect {
        NSRect(x: inset, y: top, width: max(0, width - 2 * inset), height: button)
    }

    static func split(_ row: NSRect) -> (content: NSRect, first: NSRect, second: NSRect) {
        let (second, rest) = row.divided(atDistance: button, from: .maxXEdge)
        let (first, leading) = rest.divided(atDistance: button, from: .maxXEdge)
        let content = leading.divided(atDistance: gap, from: .maxXEdge).remainder
        return (content, first, second)
    }
}

/// Search controls share a row even at the 180-point minimum sidebar width.
final class FindHeader: NSView {
    weak var find: FindPanel?
    let searchBar = QuickMoveBar()
    var search: QuickMoveField { searchBar.search }
    private let scope = ExplorerHeader.makeButton()
    private let filters = ExplorerHeader.makeButton()
    let clearFilters = ExplorerHeader.makeButton()
    let pin = ExplorerHeader.makeButton()
    var height: CGFloat {
        3 * FindLayout.gap + (clearFilters.isHidden ? 2 : 3) * FindLayout.button
    }
    private static let filterItems: [(title: String, short: String, key: WritableKeyPath<FindOptions, Bool>)] = [
        ("대소문자 구분", "Aa", \.matchCase),
        ("단어 단위 일치", "단어", \.wholeWord),
        ("정규식", "정규식", \.regex)
    ]
    var currentOnly = false {
        didSet { updateScope() }
    }
    var targetType: FindTarget = .all {
        didSet { updateFilters() }
    }
    var options = FindOptions() {
        didSet { updateFilters() }
    }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        addSubview(searchBar)
        func prepare(_ button: WorkspaceButton, _ label: String, _ action: Selector, _ symbol: String) {
            addSubview(button)
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        }
        prepare(scope, "검색 범위", #selector(showMenu), "chevron.down")
        scope.font = .r6Font(ofSize: 12)
        scope.alignment = .left
        scope.imagePosition = .imageTrailing
        scope.imageHugsTitle = true
        scope.symbolConfiguration = .init(pointSize: 9, weight: .medium)
        updateScope()
        prepare(pin, "검색 고정", #selector(togglePin), "pin")
        prepare(filters, "검색 필터", #selector(showMenu), "slider.horizontal.3")
        prepare(clearFilters, "검색 옵션 해제", #selector(resetFilters), "xmark.circle.fill")
        clearFilters.isHidden = true
        clearFilters.font = .r6Font(ofSize: 11)
        clearFilters.alignment = .left
        clearFilters.imagePosition = .imageTrailing
        clearFilters.imageHugsTitle = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        searchBar.frame = FindLayout.row(width: bounds.width, top: FindLayout.gap)
        let row = FindLayout.row(width: bounds.width, top: searchBar.frame.maxY + FindLayout.gap)
        (scope.frame, pin.frame, filters.frame) = FindLayout.split(row)
        fit(scope, title: currentOnly ? "현재 문서" : "모든 워크스페이스",
            compact: currentOnly ? "현재 문서" : "모든 공간")
        guard !clearFilters.isHidden else { return }
        clearFilters.frame = FindLayout.row(width: bounds.width, top: row.maxY)
        fit(clearFilters, title: activeFilters(compact: false).joined(separator: " · "),
            compact: activeFilters(compact: true).joined(separator: " · "))
    }

    private func fit(_ button: NSButton, title: String, compact: @autoclosure () -> String) {
        let size = title.size(withAttributes: [.font: button.font ?? NSFont.r6Font()])
        let text = ceil(size.width) + FindLayout.button <= button.bounds.width ? title : compact()
        if button.title != text { button.title = text }
    }

    func render(canPin: Bool, pinned: Bool) {
        pin.isEnabled = pinned || canPin
        pin.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pin.contentTintColor = pinned ? .controlAccentColor : .padoSecondary
        pin.toolTip = pinned ? "검색 고정 해제" : "검색 고정"
        pin.setAccessibilityLabel(pin.toolTip)
    }

    @objc private func showMenu(_ sender: NSButton) {
        guard !search.input.hasMarkedText() else { return }
        let menu = sender === scope ? scopeMenu() : filtersMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: sender.frame.minX, y: sender.frame.maxY), in: self)
    }

    private func updateScope() {
        let title = currentOnly ? "현재 문서" : "모든 공간"
        scope.setAccessibilityLabel("검색 범위, " + title)
        search.placeholderString = title + "에서 찾기"
        search.setAccessibilityLabel(search.placeholderString)
        needsLayout = true
    }

    private func activeFilters(compact: Bool) -> [String] {
        var titles = targetType == .all ? [] : [targetType.rawValue]
        for item in Self.filterItems where options[keyPath: item.key] {
            titles.append(compact ? item.short : item.title)
        }
        return titles
    }

    private func updateFilters() {
        let active = activeFilters(compact: false)
        filters.contentTintColor = active.isEmpty ? .padoSecondary : .controlAccentColor
        filters.toolTip = (["검색 필터"] + active).joined(separator: ", ")
        filters.setAccessibilityLabel(filters.toolTip)
        clearFilters.isHidden = active.isEmpty
        clearFilters.toolTip = (["검색 옵션 해제"] + active).joined(separator: ", ")
        clearFilters.setAccessibilityLabel(clearFilters.toolTip)
        needsLayout = true
        find?.needsLayout = true
    }

    func scopeMenu() -> NSMenu {
        let menu = NSMenu.r6Menu(title: "검색 범위")
        menu.autoenablesItems = false
        for current in [false, true] {
            let title = current ? "현재 문서" : "모든 공간"
            let item = menu.addItem(withTitle: title, action: #selector(choose), keyEquivalent: "")
            item.target = self
            item.representedObject = current
            item.state = current == currentOnly ? .on : .off
            item.isEnabled = !current || find?.canSearchCurrentDocument == true
        }
        return menu
    }

    func filtersMenu() -> NSMenu {
        let menu = NSMenu.r6Menu(title: "검색 필터")
        func add(_ title: String, _ value: Any, selected: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(choose), keyEquivalent: "")
            item.target = self
            item.state = selected ? .on : .off
            item.representedObject = value
        }
        for type in FindTarget.allCases {
            add(type.rawValue, type, selected: type == targetType)
        }
        menu.addItem(.separator())
        for (title, _, key) in Self.filterItems {
            add(title, key, selected: options[keyPath: key])
        }
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard !search.input.hasMarkedText() else { return }
        if let current = item.representedObject as? Bool {
            guard !current || find?.canSearchCurrentDocument == true else { return }
            currentOnly = current
        } else if let type = item.representedObject as? FindTarget {
            targetType = type
        } else if let key = item.representedObject as? WritableKeyPath<FindOptions, Bool> {
            options[keyPath: key].toggle()
        }
        applySettings()
    }

    @objc private func resetFilters() {
        guard !search.input.hasMarkedText() else { return }
        targetType = .all
        options = FindOptions()
        applySettings()
    }

    private func applySettings() {
        find?.queryChanged()
        if search.currentEditor() == nil { window?.makeFirstResponder(search) }
    }

    @objc private func togglePin() {
        guard !search.input.hasMarkedText() else { return }
        find?.togglePin()
        if search.currentEditor() == nil { window?.makeFirstResponder(search) }
    }
}
