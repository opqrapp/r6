import AppKit

/// Hold a prefix only for the window and selection that received it. Nothing is replayed into text.
@MainActor
final class CommandChord {
    private struct Pending {
        let first: CommandStroke
        let revision: Int
        let choices: [CommandStroke: String]
        let origin: CommandPaletteOrigin
    }

    private var pending: Pending?
    private var timeout: Task<Void, Never>?
    private var hint: NSTextField?
    var isWaiting: Bool { pending != nil }

    func cancel() {
        pending = nil
        timeout?.cancel()
        timeout = nil
        hint?.removeFromSuperview()
        hint = nil
    }

    func handle(_ event: NSEvent, in owner: WorkspaceWindow, using center: DesktopCommandCenter) -> Bool {
        guard isWaiting || !center.resolver.isEmpty else { return false }
        guard event.type == .keyDown, let window = owner.window, event.window === window,
              owner.canShowCommandPalette, let root = window.contentView else {
            if isWaiting { cancel() }
            return false
        }
        if let pending {
            if event.isARepeat { return true }
            cancel()
            guard event.keyCode != 53 else { return true }
            guard pending.origin.isCurrent(in: owner, window: window),
                  center.revision == pending.revision,
                  case let .chord(choices) = center.resolver.resolve(pending.first, context: owner.shortcutContext),
                  let next = CommandStroke(event: event), let id = pending.choices[next], choices[next] == id,
                  center.perform(id, in: owner) else {
                NSSound.beep()
                return true
            }
            return true
        }
        guard let first = CommandStroke(event: event),
              let choice = center.resolver.resolve(first, context: owner.shortcutContext) else { return false }
        if case let .single(id) = choice {
            return center.perform(id, in: owner)
        }
        guard case let .chord(choices) = choice, !event.isARepeat else { return true }
        pending = Pending(first: first, revision: center.revision, choices: choices,
                          origin: CommandPaletteOrigin(owner, window: window))
        let label = NSTextField.r6Label("  \(first.label) 입력됨   ·   다음 키를 누르세요   ·   Esc로 취소  ")
        label.drawsBackground = true
        label.backgroundColor = .padoPopover
        label.alignment = .center
        label.sizeToFit()
        label.frame.origin = NSPoint(x: floor(root.bounds.midX - label.frame.width / 2),
                                     y: root.isFlipped ? root.bounds.maxY - label.frame.height - 12 : 12)
        label.autoresizingMask = [.minXMargin, .maxXMargin, root.isFlipped ? .minYMargin : .maxYMargin]
        root.addSubview(label, positioned: .above, relativeTo: nil)
        hint = label
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.cancel()
        }
        return true
    }
}
