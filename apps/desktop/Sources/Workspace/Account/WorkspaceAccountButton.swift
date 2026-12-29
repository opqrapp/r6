import AppKit

/// This control belongs to the window, independently of the document's collaboration roster.
final class WorkspaceAccountButton: WorkspaceButton {
    private weak var owner: WorkspaceWindow?
    private weak var library: WorkspaceLibrary?
    private(set) var badge: AccountBadge?
    private(set) var photo: NSImage?
    private var photoTask: Task<Void, Never>?
    private(set) var popup: AccountMenu?
    private var monitor: Any?
    private weak var priorFocus: NSView?
    private var draft: String?

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }

    func install(for owner: WorkspaceWindow) {
        self.owner = owner
        title = ""
        isBordered = false
        target = self
        action = #selector(toggle)
        setAccessibilityExpanded(false)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: AccountBadge.changed, object: nil)
        for event in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            center.addObserver(self, selector: #selector(dismiss), name: event, object: owner.window)
        }
        refresh()
    }

    isolated deinit {
        photoTask?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    @objc func refresh() {
        let current = owner?.panel.explorerLibrary
        let next = current.map { AccountBadge(profile: $0.profile, server: $0.api.server, google: $0.api.googleProfile) }
        let changed = library !== current || next?.key != badge?.key
        if changed || next != badge {
            if changed { dismiss() }
            let reload = changed || next?.picture != badge?.picture
            library = current
            draft = nil
            badge = next
            if reload {
                photoTask?.cancel()
                photoTask = nil
                photo = nil
                loadPhoto()
            }
            popup?.present(draft: nil)
        }
        toolTip = badge.map { "\($0.name) · \($0.person.email)" } ?? "이 Mac에서 사용 중"
        setAccessibilityLabel((badge?.name ?? "이 Mac") + " 계정 메뉴")
        needsDisplay = true
    }

    private func loadPhoto() {
        guard photo == nil, photoTask == nil, let picture = badge?.picture, let library else { return }
        photoTask = Task { [weak self, weak library] in
            let image = await picture.load()
            guard !Task.isCancelled, let self, let library, self.library === library,
                  self.badge?.picture == picture else { return }
            photoTask = nil
            guard let image else { return }
            photo = NSImage(cgImage: image, size: .zero)
            needsDisplay = true
            popup?.updatePhoto()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let icon = NSRect(x: bounds.midX - 12, y: bounds.midY - 12, width: 24, height: 24)
        if let badge {
            badge.draw(in: icon, photo: photo)
        } else {
            NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.padoSecondary]))?
                .draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if isHighlighted || popup != nil {
            NSColor.padoSecondary.setStroke()
            let ring = NSBezierPath(ovalIn: icon.insetBy(dx: -2.5, dy: -2.5))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    @objc private func toggle() {
        if popup != nil { dismiss(); return }
        guard let owner, let window, let root = window.contentView, window.attachedSheet == nil else { return }
        refresh()
        loadPhoto()
        let popup = AccountMenu(button: self, owner: owner)
        self.popup = popup
        priorFocus = window.firstResponder as? NSView
        if let text = priorFocus as? NSTextView, text.isFieldEditor, let control = text.delegate as? NSControl {
            priorFocus = control
        }
        root.addSubview(popup)
        popup.present(draft: draft)
        setAccessibilityExpanded(true)
        needsDisplay = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown,
                                                              .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, let popup = self.popup, event.window === self.window else { return event }
            if event.type == .keyDown {
                if event.modifierFlags.contains(.command) {
                    let opensPanel = [DesktopCommand.settings, .keyboardShortcuts, .keybindingsJSON, FindCommands.open, .palette].contains {
                        guard let shortcut = $0.current.shortcut else { return false }
                        return shortcut == CommandShortcut(event: event)
                    }
                    if !popup.isEditing || opensPanel { self.dismiss() }
                }
            } else {
                let point = event.locationInWindow
                if !popup.bounds.contains(popup.convert(point, from: nil)),
                   !self.bounds.contains(self.convert(point, from: nil)) { self.dismiss() }
            }
            return event
        }
    }

    @objc func dismiss() {
        guard let popup else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        draft = popup.draft
        let focused = window?.firstResponder as? NSView
        if focused === popup || focused?.isDescendant(of: popup) == true {
            if let priorFocus, priorFocus.window === window, !priorFocus.isHiddenOrHasHiddenAncestor {
                window?.makeFirstResponder(priorFocus)
            } else {
                window?.makeFirstResponder(owner?.editor)
            }
        }
        priorFocus = nil
        popup.removeFromSuperview()
        self.popup = nil
        setAccessibilityExpanded(false)
        needsDisplay = true
    }
}
