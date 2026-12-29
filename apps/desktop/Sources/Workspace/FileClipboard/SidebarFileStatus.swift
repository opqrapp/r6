import AppKit

/// Keep the operation visible even if the source folder has been collapsed.
final class SidebarFileStatus: NSTextField {
    private var pending = ""
    private var dismissal: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        maximumNumberOfLines = 1
        lineBreakMode = .byTruncatingMiddle
        font = .r6Font(ofSize: 12)
        textColor = .padoSecondary
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func update(_ entries: [WorkspaceEntry], move: Bool) {
        dismissal?.cancel()
        let name = entries.count > 1 ? "\(entries.count)개 항목" : entries.first?.name ?? ""
        pending = entries.isEmpty ? "" : name + (move ? " · 이동 대기" : " · 복사됨")
        display(pending)
    }

    func notice(_ message: String) {
        dismissal?.cancel()
        display(message)
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self else { return }
            display(pending)
        }
    }

    private func display(_ message: String) {
        stringValue = message
        toolTip = message.isEmpty ? nil : message
        isHidden = message.isEmpty
        superview?.needsLayout = true
    }
}

extension WorkspaceSidebar {
    func displayFileClipboard(_ transfer: WorkspaceFileTransfer?) {
        let source = pendingClipboard?.origin(in: self)
        if source == nil { pendingClipboard = nil }
        let entries = pendingClipboard?.entries ?? transfer.map { [$0.source] } ?? []
        let move = pendingClipboard?.move ?? transfer?.move ?? false
        showCutFiles(move ? Set(entries.map(\.id)) : [], in: source ?? active)
        fileStatus.update(entries, move: move)
    }
}
