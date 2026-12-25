import AppKit

private final class WorkspaceRootButton: NSButton {
    weak var tree: WorkspaceSidebar?

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .pointingHand)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = tree?.acceptsRootDrop(sender) == true
        highlight(accepted)
        return accepted ? .move : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlight(false)
        return tree?.dropAtRoot(sender) == true
    }
}

final class NavigationSidebar: NSVisualEffectView {
    let tree: WorkspaceSidebar
    let search = QuickMoveField()
    let list = NavigationList()
    private let scroll = NSScrollView()
    private let header = WorkspaceRootButton()
    private let title = NSTextField(labelWithString: "")
    private let add = WorkspaceButton()
    private let section = WorkspaceButton()
    private let disclosure = NSImageView()
    private let hint = NSTextField(labelWithString: "경로 옆 별표로 추가하세요")
    private let listHeading = NSTextField(labelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "")
    private var collapsed = false
    private(set) var isSearching = false
    private(set) var pins: [SidebarDestination] = []
    private(set) var contents: [SidebarDestination]?
    weak var controller: WorkspaceWindow?

    override var isFlipped: Bool { true }

    init(name: String) {
        tree = WorkspaceSidebar(name: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        material = .sidebar
        blendingMode = .behindWindow
        header.title = name
        header.isBordered = false
        header.font = .systemFont(ofSize: 14, weight: .semibold)
        header.alignment = .left
        header.cell?.lineBreakMode = .byTruncatingTail
        header.toolTip = "\(name) 최상위 선택"
        header.setAccessibilityLabel(header.toolTip)
        header.tree = tree
        header.registerForDraggedTypes([WorkspaceSidebar.dragType])
        header.target = self
        header.action = #selector(selectRoot)
        title.font = header.font
        add.isBordered = false
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageOnly
        add.toolTip = "항목 추가"
        add.setAccessibilityLabel("항목 추가")
        add.target = self
        add.action = #selector(showAddMenu)
        search.panel = self
        list.panel = self
        section.isBordered = false
        section.font = .systemFont(ofSize: 12, weight: .semibold)
        section.alignment = .left
        section.title = "바로가기"
        section.contentTintColor = .secondaryLabelColor
        section.target = self
        section.action = #selector(toggleSection)
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        disclosure.setAccessibilityElement(false)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        listHeading.font = section.font
        listHeading.textColor = .secondaryLabelColor
        listHeading.lineBreakMode = .byTruncatingTail
        empty.font = .systemFont(ofSize: 13)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        // The full-width button above the decorative chevron handles both clicks.
        for view in [header, title, add, search, disclosure, section, scroll, hint, empty, listHeading, tree] {
            addSubview(view)
        }
        tree.onSelect = { [weak self] in self?.list.deselectAll(nil) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        header.frame = NSRect(x: 16, y: 9, width: max(0, w - 58), height: 26)
        title.frame = NSRect(x: 14, y: 12, width: max(0, w - 28), height: 20)
        add.frame = NSRect(x: w - 36, y: 9, width: 26, height: 26)
        search.frame = NSRect(x: 12, y: 42, width: max(0, w - 24), height: 26)
        section.frame = NSRect(x: 16, y: 42, width: max(0, w - 28), height: 24)
        disclosure.frame = NSRect(x: w - SidebarTree.disclosureInset - 8, y: section.frame.midY - 8,
                                  width: 16, height: 16)
        let inTree = list.mode == .pins
        listHeading.frame = NSRect(x: 14, y: isSearching ? 79 : 45, width: max(0, w - 28), height: 19)
        var y = inTree ? section.frame.maxY : listHeading.frame.maxY + 3
        var height = max(0, h - y)
        if inTree {
            let needed = list.numberOfRows > 0
                ? list.rect(ofRow: list.numberOfRows - 1).maxY + list.rect(ofRow: 0).minY + 2 : 0
            height = collapsed ? 0 : min(needed, height * 0.45)
        }
        scroll.frame = NSRect(x: 0, y: y, width: w, height: height)
        list.sizeLastColumnToFit()
        empty.frame = NSRect(x: 12, y: y + 18, width: max(0, w - 24), height: 47)
        y += height
        if !hint.isHidden {
            hint.frame = NSRect(x: 14, y: y + 3, width: max(0, w - 28), height: 19)
            y += 26
        }
        if inTree {
            listHeading.frame.origin.y = y + 7
            y += 28
        }
        // A hidden tree keeps its previous viewport so switching modes won't lose the scroll position.
        if inTree { tree.frame = NSRect(x: 0, y: y, width: w, height: max(0, h - y)) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changedDensity = (frame.width < 230) != (newSize.width < 230)
        super.setFrameSize(newSize)
        if changedDensity && controller != nil { render() }
    }

    func update(_ pins: [SidebarDestination], contents: [SidebarDestination]? = nil) {
        self.pins = pins
        self.contents = contents
    }

    func render() {
        guard let controller else { return }
        let mode: NavigationList.Mode
        let items: [SidebarDestination]
        if isSearching {
            mode = .search
            title.stringValue = "빠른 이동"
            let term = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            items = controller.navigation.results(term, entries: controller.entries, pins: pins)
            listHeading.stringValue = term.isEmpty ? "최근 문서" : "검색 결과"
            empty.stringValue = term.isEmpty ? "최근에 연 문서가 없습니다." : "일치하는 제목이 없습니다."
        } else if let contents {
            mode = .contents
            items = contents
            title.stringValue = "이 문서 목차"
            listHeading.stringValue = controller.activeEntry?.name ?? ""
            empty.stringValue = "목차에 표시할 행이 없습니다."
        } else {
            mode = .pins
            items = pins
            listHeading.stringValue = "폴더와 문서"
            let symbol = collapsed ? "chevron.right" : "chevron.down"
            disclosure.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        header.isHidden = mode != .pins
        add.isHidden = mode != .pins
        title.isHidden = mode == .pins
        search.isHidden = !isSearching
        section.isHidden = mode != .pins
        disclosure.isHidden = mode != .pins
        hint.isHidden = mode != .pins || !pins.isEmpty || collapsed
        section.toolTip = mode == .pins ? (collapsed ? "바로가기 펼치기" : "바로가기 접기") : nil
        section.setAccessibilityLabel(section.title)
        section.setAccessibilityExpanded(mode == .pins && !collapsed)
        tree.isHidden = mode != .pins
        scroll.isHidden = items.isEmpty || (mode == .pins && collapsed)
        empty.isHidden = mode == .pins || !items.isEmpty
        list.show(items, mode: mode, current: controller.currentTarget, narrow: frame.width < 230)
        controller.rail.refresh()
        needsLayout = true
    }

    @objc private func selectRoot() {
        controller?.returnToTree()
        tree.selectRoot()
    }

    @objc private func showAddMenu() {
        tree.showAddMenu(add)
    }

    @objc private func toggleSection() {
        collapsed.toggle()
        render()
    }

    func revealPin(_ target: SidebarTarget) {
        guard let row = pins.firstIndex(where: { $0.target == target }) else { return }
        collapsed = false
        render()
        if list.mode == .pins {
            layoutSubtreeIfNeeded()
            list.scrollRowToVisible(row)
        }
    }

    func movePin(_ target: SidebarTarget, to index: Int) {
        guard let controller, pins.indices.contains(index) else { return }
        controller.navigation.move(target, to: index)
        controller.updateNavigation()
        list.select(index)
    }

    func beginSearch() {
        isSearching = true
        render()
    }

    func endSearch() {
        guard isSearching else { return }
        isSearching = false
        search.stringValue = ""
        render()
        controller?.restoreAfterSearch()
    }

    func cancel() {
        if isSearching { endSearch() }
        else if contents != nil { controller?.returnToTree() }
        window?.makeFirstResponder(controller?.editor)
    }

    func activate(_ item: SidebarDestination, mode: NavigationList.Mode) {
        guard let controller else { return }
        do {
            try controller.openDestination(item, from: mode)
        } catch {
            controller.showError(error)
        }
    }
}
