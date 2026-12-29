import AppKit

extension WorkspaceWindow {
    var canShowCommandPalette: Bool {
        guard let window, window.isKeyWindow, commandPalette == nil, shortcutEditor == nil,
              !importing, !panes.switching,
              window.attachedSheet == nil, !panel.settings.popover.isShown, current?.privateActionPending != true,
              editor?.composition.pending == nil, editor?.isPreparingImagePaste != true,
              (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
        return true
    }

    @objc func showCommandPalette(_ sender: Any?) { openCommandPalette(using: .shared) }

    func openCommandPalette(using center: DesktopCommandCenter) {
        guard canShowCommandPalette, let window, let root = window.contentView else { return }
        commandChord.cancel()
        let commands = center.availableCommands(in: self)
        let overlay = CommandPalette(owner: self, window: window, center: center, commands: commands)
        commandPalette = overlay
        overlay.present(in: root)
    }
}

final class CommandPalette: NSView, NSTextFieldDelegate {
    private weak var owner: WorkspaceWindow?
    private let center: DesktopCommandCenter
    private let origin: CommandPaletteOrigin
    private let commands: [DesktopCommand]
    private let icon = NSImageView()
    private let close = WorkspaceButton("Esc")
    private let search = NSTextField()
    private let searchCell = CommandPaletteCell(textCell: "")
    let results = CommandPaletteResults()
    var input: CommandPaletteInput { searchCell.input }
    override var isFlipped: Bool { true }

    fileprivate init(owner: WorkspaceWindow, window: NSWindow, center: DesktopCommandCenter,
                     commands: [DesktopCommand]) {
        self.owner = owner
        self.center = center
        self.commands = commands
        origin = CommandPaletteOrigin(owner, window: window)
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        setAccessibilityRole(.group)
        setAccessibilityLabel("명령 팔레트")
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = .padoSecondary
        close.isBordered = false
        close.font = .r6Font(ofSize: 12)
        close.contentTintColor = .padoSecondary
        close.target = self
        close.action = #selector(cancel)
        close.setAccessibilityLabel("명령 팔레트 닫기")
        search.cell = searchCell
        search.isEditable = true
        search.isSelectable = true
        search.isBordered = false
        search.isBezeled = false
        search.usesSingleLineMode = true
        searchCell.wraps = false
        searchCell.isScrollable = true
        search.drawsBackground = false
        search.focusRingType = .none
        search.placeholderString = "명령 검색"
        search.font = .r6Font(ofSize: 15)
        search.delegate = self
        search.setAccessibilityLabel("명령 검색")
        search.setAccessibilityHelp("위아래 방향키로 선택하고 Return으로 실행하거나 Esc로 취소합니다.")
        input.palette = self
        results.onConfigure = { [weak self] command in self?.configure(command) }
        results.onChoose = { [weak self] command in self?.choose(command) }
        for view in [icon, search, close, results] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    fileprivate func present(in root: NSView) {
        frame = root.bounds
        root.addSubview(self, positioned: .above, relativeTo: nil)
        refresh()
        layoutSubtreeIfNeeded()
        guard let window, window.makeFirstResponder(search), window.firstResponder === input else {
            cancel()
            return
        }
    }

    func refresh() {
        guard !input.hasMarkedText() else { return }
        results.show(CommandPaletteSearch.matches(input.string, in: commands))
        needsLayout = true
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func controlTextDidEndEditing(_ obj: Notification) {
        // An external tab change can move focus without a click on the overlay.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, window.firstResponder !== input else { return }
            dismiss()
        }
    }

    func chooseSelection() {
        if let selection = results.selection { choose(selection.command) }
    }

    private func configure(_ command: DesktopCommand) {
        guard !input.hasMarkedText(), let owner, let window, window.isKeyWindow,
              window.firstResponder === input, owner.commandPalette === self else { return }
        dismiss()
        if origin.restore(in: owner, window: window) {
            owner.openKeyboardShortcuts(using: center, commandID: command.id)
        }
    }

    private func choose(_ command: DesktopCommand) {
        guard !input.hasMarkedText(), let owner, let window, window.isKeyWindow,
              window.firstResponder === input, owner.commandPalette === self else { return }
        dismiss()
        guard origin.restore(in: owner, window: window), owner.canShowCommandPalette,
              center.perform(command.id, in: owner) else {
            window.subtitle = "현재 위치에서는 ‘\(command.title)’ 명령을 실행할 수 없습니다."
            return
        }
    }

    @objc func cancel() {
        guard let owner, let window, owner.commandPalette === self else { return }
        let restoreFocus = window.firstResponder === input || window.firstResponder === close
        dismiss()
        if restoreFocus { _ = origin.restore(in: owner, window: window) }
    }

    func dismiss() {
        if owner?.commandPalette === self { owner?.commandPalette = nil }
        removeFromSuperview()
    }

    override func mouseDown(with event: NSEvent) {
        if !card.contains(convert(event.locationInWindow, from: nil)) { cancel() }
    }

    private var card: NSRect {
        let width = min(548, max(0, bounds.width - 48))
        let y = min(100, max(44, floor(bounds.height * 0.1)))
        let height = min(results.preferredHeight + 58, max(58, bounds.height - y - 18))
        return NSRect(x: floor(bounds.midX - width / 2), y: y, width: width, height: height)
    }

    override func layout() {
        super.layout()
        let frame = card
        icon.frame = NSRect(x: frame.minX + 16, y: frame.minY + 13, width: 18, height: 18)
        search.frame = NSRect(x: icon.frame.maxX + 8, y: frame.minY + 11, width: max(0, frame.width - 98), height: 24)
        close.frame = NSRect(x: frame.maxX - 46, y: frame.minY + 10, width: 36, height: 24)
        results.frame = NSRect(x: frame.minX + 6, y: frame.minY + 51,
                               width: max(0, frame.width - 12), height: frame.height - 58)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.12).setFill()
        bounds.fill()
        let frame = card
        let shape = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.set()
        NSColor.padoPopover.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.padoSeparator.setStroke()
        shape.stroke()
        NSColor.padoSeparator.setFill()
        NSRect(x: frame.minX, y: frame.minY + 44, width: frame.width, height: 1).fill()
    }
}
