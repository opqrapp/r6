import AppKit

/// A tile can be reused for a different tab while a status request is in flight.
final class PublicationButton: WorkspaceButton {
    private weak var owner: WorkspaceWindow?
    private weak var editor: OutlineEditor?
    private var document: String?
    private var check: Task<Void, Never>?
    private var popover: PublicationPopover?
    private var lastChecked: Date?
    var draft: PublicationOptions.Draft?

    init() {
        super.init(frame: .zero)
        isHidden = true
        isBordered = false
        font = .r6Font(ofSize: 12, weight: .medium)
        imageHugsTitle = true
        image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 13, weight: .medium)
    }

    required init?(coder: NSCoder) { nil }

    func width(compact: Bool) -> CGFloat {
        let position: NSControl.ImagePosition = compact ? .imageOnly : .imageLeading
        if imagePosition != position { imagePosition = position }
        return compact ? 26 : ceil(attributedTitle.size().width) + 30
    }

    func configure(owner: WorkspaceWindow, pane: UUID) {
        self.owner = owner
        let content = owner.paneLayout.group(pane).flatMap { owner.panes.contents[$0.active] }
        let target = content.flatMap { PublicationTarget(owner: owner, content: $0) }
        guard document != target?.key || editor !== content?.editor else { return }
        reset()
        document = target?.key
        editor = content?.editor
        isHidden = target == nil
        superview?.needsLayout = true
        if let target {
            show(active: false)
            refresh(target)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(checkStatus),
                                                      name: NSWindow.didBecomeKeyNotification, object: newWindow)
            } else {
                reset()
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func reset() {
        check?.cancel()
        check = nil
        lastChecked = nil
        let previous = popover
        popover = nil
        previous?.dismiss()
        setAccessibilityExpanded(false)
    }

    private var targetForTab: PublicationTarget? {
        guard let owner, let header = superview as? PaneHeader,
              let tab = owner.paneLayout.group(header.id)?.active, let content = owner.panes.contents[tab],
              content.editor === editor, let target = PublicationTarget(owner: owner, content: content),
              target.key == document else { return nil }
        return target
    }

    @objc private func checkStatus() {
        guard popover == nil, !isHiddenOrHasHiddenAncestor, let target = targetForTab,
              lastChecked.map({ Date().timeIntervalSince($0) > 15 }) ?? true else { return }
        refresh(target)
    }

    private func refresh(_ target: PublicationTarget) {
        check?.cancel()
        check = Task { [weak self] in
            do {
                let state = try await target.load()
                guard !Task.isCancelled, let self, target.key == document else { return }
                reflect(state)
            } catch {
                guard !Task.isCancelled, let self, target.key == document else { return }
                toolTip = "게시 상태를 확인하려면 다시 여세요. " + error.localizedDescription
            }
        }
    }

    private func show(active: Bool) {
        title = active ? "게시 중" : "게시"
        contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        toolTip = active ? "문서 전체 게시 중 · 게시 설정 및 중단" : "문서 전체를 웹에 게시"
        setAccessibilityLabel(toolTip)
        superview?.needsLayout = true
    }

    private func reflect(_ state: PublicationState) {
        check?.cancel()
        check = nil
        lastChecked = Date()
        show(active: state.active)
        guard state.active, state.expiresAt > 0 else { return }
        let end = Date(timeIntervalSince1970: Double(state.expiresAt))
        check = Task { [weak self] in
            // Long publication periods can exceed the clock's nanosecond range.
            repeat {
                // The device clock may be ahead of a still-active server deadline.
                let remaining = end.timeIntervalSinceNow
                let delay = remaining > 0 ? min(86_400, max(1, remaining)) : 60
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            } while end.timeIntervalSinceNow > 0
            guard !Task.isCancelled, let self, let target = targetForTab else { return }
            refresh(target)
        }
    }

    func present(in owner: WorkspaceWindow) {
        if let popover { popover.performClose(self); return }
        guard owner.editor === editor, let editor, !editor.hasMarkedText(),
              let target = targetForTab, let window, window.isVisible, !visibleRect.isEmpty else { return }
        check?.cancel()
        check = nil
        let popover = PublicationPopover(target: target, button: self, editor: editor)
        self.popover = popover
        popover.present(at: self)
        setAccessibilityExpanded(popover.isShown)
        if !popover.isShown { closed(popover) }
    }

    func closed(_ sender: PublicationPopover) {
        guard sender === popover else { return }
        popover = nil
        setAccessibilityExpanded(false)
        if let target = targetForTab, check == nil { refresh(target) }
    }

    func activeOwner(for key: String) -> WorkspaceWindow? {
        guard let owner, !owner.importing, !owner.panes.switching, owner.window?.attachedSheet == nil,
              owner.editor === editor, !isHiddenOrHasHiddenAncestor, targetForTab?.key == key else { return nil }
        return owner
    }

    func received(_ state: PublicationState, for key: String) {
        guard let owner = activeOwner(for: key) else { return }
        for host in owner.space.windows {
            for tile in host.paneView.tiles.values where tile.publication.document == key {
                tile.publication.reflect(state)
            }
        }
    }
}
